# frozen_string_literal: true

require 'fileutils'
require 'socket'
require 'tmpdir'
require 'uri'
require 'fast_rspec'
require 'fast_rspec/isolation'

# Runs scenarios against real servers, whose URLs come from the environment:
#   FAST_RSPEC_TEST_POSTGRES_URL  postgres://postgres:postgres@127.0.0.1:5432
#   FAST_RSPEC_TEST_MYSQL_URL     mysql://root:mysql@127.0.0.1:3306
#   FAST_RSPEC_TEST_REDIS_URL     redis://127.0.0.1:6379, a server of the suite's own: it is
#                                 flushed afterwards, and must be empty to begin with
#   FAST_RSPEC_TEST_OLD_REDIS_URL another one, of a version before 8, that is left as it is
#   FAST_RSPEC_TEST_DRAGONFLY_URL Dragonfly, which speaks Redis' language; left as it is, too
# A user allowed to create databases is needed. Tests of an absent server are skipped.
module IsolationHelper
  WORKERS = 3
  @reported = {}

  def self.report_skip(variable)
    return if @reported[variable]

    @reported[variable] = true
    puts "SKIP: #{variable} is not set; tests that need this server do not run"
  end

  # Reports what each worker's `shutdown` block returned, once every worker ran its units.
  class Driver
    attr_reader :results, :failures, :units

    def initialize(units, work, report)
      @units = Array.new(units, &:itself)
      @work = work
      @report = report
      @results = {}
      @failures = []
    end

    def id(unit) = "unit #{unit}"
    def group(unit) = FastRspec::Runner::Group.new('isolation_test.rb', id(unit))
    def weight(_unit) = 1
    def tests(unit) = [id(unit)]
    def filtered? = false
    def random_order? = false
    def failed_before?(_unit) = false
    def exclusive?(_unit) = false
    def fail_fast? = false
    def held(_unit, _payload, _soon) = nil
    def boot(_id) = nil

    def compare(_unit, first, second) = [second, !second.nil?, (first unless second)]

    def call(unit, notes)
      @work.call(unit)
      nil
    rescue StandardError => e
      notes.failed!
      "#{e.class}: #{e.message} #{e.backtrace.first(3)}"
    end

    def shutdown = @report.call
    def result(_unit, payload, _slot) = (@failures << payload if payload)
    def crashed(_unit, reason, _slot) = @failures << reason
    def finished(payload, slot) = @results[slot.id] = payload
    def interrupted = nil
    def test_on(_thread) = nil
    def stop_early = nil
    def assertions = []
    def heeds_exit_status? = true
    def cleans_up_last? = false
  end

  # A scenario changes process-global state (connections, ENV, hooks), so it gets a process and
  # a project directory of its own. Returns the block's value.
  def in_project(&block)
    reader, writer = IO.pipe
    writer.binmode
    pid = Process.fork do
      reader.close
      writer.write(Marshal.dump(outcome_of(&block)))
      writer.close
      exit!(0)
    end
    writer.close
    status, value = Marshal.load(reader.read) # rubocop:disable Security/MarshalLoad -- our own child
    status == :ok ? value : raise(status, value)
  ensure
    Process.wait(pid) if pid
  end

  # `:ok` and the block's value, or what the test is to raise.
  def outcome_of(&)
    [:ok, in_directory(&)]
  rescue Minitest::Skip => e
    [Minitest::Skip, e.message]
  rescue Exception => e # rubocop:disable Lint/RescueException -- re-raised in the test
    [RuntimeError, "#{e.class}: #{e.message}\n#{e.backtrace.first(6).join("\n")}"]
  end

  # `exit!` skips the handlers that would delete other temporary files, so they go with the project.
  def in_directory(&)
    Dir.mktmpdir do |dir|
      ENV['TMPDIR'] = dir
      Dir.mkdir(project = File.join(File.realpath(dir), 'project'))
      Dir.chdir(project, &)
    end
  end

  # Every worker runs `work` for its share of the units, then `report`; returns the reports by
  # worker id.
  # Work that is over at once is not worth a second worker, so by default it lasts a little.
  def run_workers(pool: :fork, workers: WORKERS, units: workers * 4, work: ->(_) { sleep 0.02 }, &report)
    report ||= -> {}
    FastRspec::Isolation.install!
    FastRspec.configuration.workers = workers
    FastRspec.configuration.pool = pool
    driver = Driver.new(units, work, report)
    log = FastRspec::Runner::RuntimeLog.new(nil)
    FastRspec::Runner.run(driver, FastRspec::Runner::Scheduler.new(driver, log))
    raise driver.failures.join("\n") if driver.failures.any?

    driver.results
  end

  # Waits in a unit until each worker has one. Without that, one that comes early may do the work of all.
  def all_have_begun(workers = WORKERS)
    FileUtils.touch("begun#{FastRspec::Runner.worker_id}")
    sleep(0.01) until workers.times.all? { |id| File.exist?("begun#{id}") }
    true
  end

  def server(variable)
    ENV.fetch(variable) do
      IsolationHelper.report_skip(variable)
      skip "#{variable} is not set"
    end
  end

  def postgres(database) = sql_config(server('FAST_RSPEC_TEST_POSTGRES_URL'), 'postgresql', database)
  def mysql(database) = sql_config(server('FAST_RSPEC_TEST_MYSQL_URL'), 'trilogy', database)

  # What comes in at a socket by that path goes to the server.
  def pass_on(path, host, port)
    listener = UNIXServer.new(path)
    Thread.new do
      loop do
        ends = [listener.accept, TCPSocket.new(host, port)]
        [ends, ends.reverse].each { |from, to| Thread.new { IO.copy_stream(from, to) && to.close_write } }
      end
    end
  end

  def redis_url = server('FAST_RSPEC_TEST_REDIS_URL').chomp('/')

  def sql_config(url, adapter, database)
    uri = URI.parse(url)
    { 'adapter' => adapter, 'host' => uri.host, 'port' => uri.port, 'username' => uri.user,
      'password' => uri.password, 'database' => database }
  end

  def load_active_record
    require 'active_record'
    ActiveRecord::Migration.verbose = false
    ENV['RAILS_ENV'] = 'test'
  end

  # Starts from an empty server-side database and leaves Active Record connected to it. Drops
  # what earlier runs left: the database and its clones, named as this suite names them, `frs_`
  # first, and nothing else on the server.
  def create_database(config)
    load_active_record
    name = config.fetch('database')
    raise ArgumentError, "#{name} is not a name of this suite's" unless name.match?(/\Afrs_[\w-]+_test\z/)

    maintenance = config['adapter'] == 'postgresql' ? 'postgres' : nil
    ActiveRecord::Base.establish_connection(config.merge('database' => maintenance))
    connection = ActiveRecord::Base.connection
    # A table of another database may refer to one in this.
    connection.execute('SET SESSION foreign_key_checks = 0') unless maintenance
    existing(connection).grep(/\A#{name}(_run\d+)?([-_]?\d+)?\z/).each do |database|
      connection.execute("DROP DATABASE #{connection.quote_column_name(database)}")
    end
    connection.execute("CREATE DATABASE #{connection.quote_column_name(name)}")
    ActiveRecord::Base.configurations = { 'test' => config }
    ActiveRecord::Base.establish_connection(:test)
  end

  def existing(connection)
    postgres = connection.adapter_name == 'PostgreSQL'
    connection.select_values(postgres ? 'SELECT datname FROM pg_database' : 'SHOW DATABASES')
  end

  def define_users
    ActiveRecord::Schema.define(version: 1) do
      create_table(:users) { |t| t.string :name }
      create_table(:posts) { |t| t.references :user, foreign_key: true }
    end
    Object.const_set(:User, Class.new(ActiveRecord::Base))
    Object.const_set(:Post, Class.new(ActiveRecord::Base))
  end

  def separator
    load_active_record
    ActiveRecord.gem_version >= Gem::Version.new('8.1') ? '_' : '-'
  end
end
