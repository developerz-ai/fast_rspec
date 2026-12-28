# frozen_string_literal: true

require 'securerandom'
require 'tmpdir'
require 'fast_rspec/isolation'
require_relative '../support/ruby_command'

class IsolationTest < Minitest::Test
  Isolation = FastRspec::Isolation
  SQLite = Isolation::Databases::SQLite

  # A connector and its session in one, for a server with nothing in its databases, whose marks these are.
  MysqlSession = Struct.new(:lower_case_table_names, :databases) do
    def executed = @executed ||= []
    def session(_database) = yield(self)
    def execute(sql) = executed << sql
    def quote(value) = "'#{value}'"
    def quote_name(name) = "`#{name}`"

    def rows(sql)
      case sql
      when /@@lower_case_table_names/ then [[lower_case_table_names]]
      when /@@max_connections/ then [[151]]
      when /Threads_connected/ then [%w[Threads_connected 1]]
      when /CONNECTION_ID/ then [[1]]
      when /default_character_set_name/ then [%w[utf8mb4 utf8mb4_bin]]
      when /\ASELECT schema_name, CASE/ then databases.to_a
      else []
      end
    end
  end

  def test_slots_leave_serial_runs_alone
    assert_equal([9887, 'files'], [Isolation.port(9887, nil), Isolation.name('files', nil)])
    assert_equal([9889, 'files_2'], [Isolation.port(9887, 2), Isolation.name('files', 2)])
  end

  # On JRuby and TruffleRuby they do so at the very same time.
  def test_threads_that_end_at_once_are_all_counted
    isolation = Isolation.dup
    isolation.instance_variable_set(:@resources, [])
    isolation.instance_variable_set(:@workers, 80_000)
    Array.new(8) { |id| Thread.new { 10_000.times { isolation.send(:release, id) } } }.each(&:join)

    assert_equal 0, isolation.instance_variable_get(:@workers)
  end

  # What it could not clean up is reported, and the next workers have nothing to do with it.
  def test_a_worker_that_cannot_clean_up_is_counted_too
    isolation = Isolation.dup
    isolation.instance_variable_set(:@resources, [Class.new { def self.release(_id) = raise('is in use') }])
    isolation.instance_variable_set(:@workers, 1)

    assert_raises(RuntimeError) { isolation.send(:release, 0) }
    assert_equal 0, isolation.instance_variable_get(:@workers)
  end

  def test_tmp_dir_is_created_per_worker
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        path = Isolation.tmp_dir('uploads', worker: 1)

        assert_equal([true, 'tmp/fast_rspec/w1/uploads'], [File.directory?(path), path.delete_prefix("#{Dir.pwd}/")])
      end
    end
  end

  def test_sqlite_recognises_databases_without_a_file
    names = [nil, '', ':memory:', 'file::memory:?cache=shared', 'storage/test.sqlite3']

    assert_equal(['storage/test.sqlite3'], names.reject { |name| SQLite.memory?(name) })
    assert_equal([nil, '', ':memory:'], names.select { |name| SQLite.private?(name) })
    assert_equal('/data/app_test.sqlite3', SQLite.path('file:/data/app_test.sqlite3?mode=rw'))
  end

  # They have nothing else that would keep them apart.
  def test_runs_without_a_place_for_a_lock_draw_different_numbers
    numbers = Array.new(5000) { Isolation::Databases::Runs.send(:unlisted) { true } }

    assert_equal(numbers.size, numbers.uniq.size)
  end

  # A server cuts an overlong name short, into the template's or another clone's: such a name
  # is refused before anything is dropped. PostgreSQL counts bytes, MySQL characters.
  def test_a_name_the_server_would_cut_short_is_refused
    databases = Isolation::Databases
    accents = 'é' * 31
    postgresql = databases::Postgresql.new(nil, 'app_test')
    mysql = databases::Mysql.new(nil, 'app_test')

    [[postgresql, "#{accents}_0"], [mysql, 'x' * 65]].each do |engine, name|
      assert_raises(Isolation::Error) { engine.place(name) }
    end
    # MySQL counts characters: these fit whole, so they stay two names.
    assert_equal(["#{accents}_0", "#{accents}_1"], ["#{accents}_0", "#{accents}_1"].map { |name| mysql.place(name) })
  end

  # A lock tells runs apart by the names of their templates.
  def template_name = "App_#{SecureRandom.hex(6)}_test"

  def mysql_engine(session, template, name = nil)
    engine = Isolation::Databases::Mysql.new(session, template)
    engine.named_by { name } if name
    engine.prepare
    engine.claim(1, [engine])
    engine
  end

  # On Windows and macOS `APP_TEST` is the template `app_test`: creating it anew would drop that.
  def test_a_name_that_differs_from_the_templates_in_case_is_the_template_where_mysql_says_so
    { '1' => true, '0' => false }.each do |setting, same|
      template = template_name
      engine = mysql_engine(MysqlSession.new(setting, { template => nil }), template, template.upcase)

      assert_equal(same, engine.ready?(0))
    end
  end

  def test_a_user_who_may_not_create_databases_is_told_what_to_do
    template = template_name
    session = MysqlSession.new('0', { template => nil })
    engine = mysql_engine(session, template)
    def session.execute(sql) = sql.start_with?('CREATE') && raise("Access denied for user 'app'@'%' to database 'x'")
    error = assert_raises(Isolation::Error) { engine.provision(0) }

    assert_match(/may not make #{template}.0.*FAST_RSPEC_WORKERS=1.*Access denied/m, error.message)
  end

  # macOS (2) keeps the case a database was created with, and finds it by any.
  def test_a_clone_listed_in_another_case_is_used_again
    template = template_name
    clone = Isolation::Databases.clone_name(template, 0)
    mark = "#{clone.downcase}: fast_rspec's copy of #{template.downcase}"
    session = MysqlSession.new('2', { template => nil, clone => mark })
    engine = mysql_engine(session, template)
    engine.provision(0)

    assert_equal(clone.downcase, engine.name(0))
    assert_empty(session.executed.grep(/DATABASE/))
  end

  def test_a_database_without_our_mark_keeps_its_name
    [nil, '', "somebody's copy"].each do |mark|
      template = template_name
      databases = { template => nil, Isolation::Databases.clone_name(template, 0) => mark }

      assert_equal(Isolation::Databases.clone_name("#{template}_run2", 0),
                   mysql_engine(MysqlSession.new('0', databases), template).name(0))
    end
  end

  # Nothing of a gem's is to be called on it.
  def test_a_class_of_the_projects_own_is_no_client_of_redis
    code = <<~RUBY
      require 'fast_rspec/base'
      require 'fast_rspec/isolation'
      RedisClient = Class.new
      module Redis; Client = Class.new; end
      print FastRspec::Isolation::Redis.client_classes, FastRspec::Isolation::Redis.applies?
    RUBY
    out, err, = RubyCommand.capture({ 'RUBYOPT' => nil, 'REDIS_URL' => nil }, '-Ilib', '-e', code)

    assert_equal(['[]false', ''], [out, err])
  end

  # JRuby raises for `ObjectSpace.each_object` of anything but classes, and no worker could start.
  def test_connections_of_no_pool_are_looked_for_on_every_ruby
    code = <<~RUBY
      require 'fast_rspec/base'
      require 'fast_rspec/isolation'
      module ActiveRecord; module ConnectionAdapters; NullPool = Class.new; PostgreSQLAdapter = Class.new; end; end
      store = FastRspec::Isolation::Databases::ActiveRecordStore.allocate
      store.instance_variable_set(:@configs, [Struct.new(:adapter, :database).new('postgresql', 'app_test')])
      store.disconnect_loose
      print 'looked'
    RUBY
    out, err, = RubyCommand.capture({ 'RUBYOPT' => nil }, '-Ilib', '-e', code)

    assert_equal(['looked', ''], [out, err])
  end

  def test_redis_replies_after_a_discarded_transaction_are_read_as_usual
    session = Isolation::Redis::Session.new(0)
    namespace = Isolation::Redis::Namespace.new('p:', nil)
    names = %w[MULTI BLPOP DISCARD XREAD BLPOP]
    replies = ['OK', 'QUEUED', 'OK', { 'p:events' => [] }, ['p:list', 'p:value']]
    read = names.zip(replies).map do |name, reply|
      session.receive(Isolation::Redis::Session::Sent.new(name, namespace), reply)
    end

    assert_equal(['OK', 'QUEUED', 'OK', { 'events' => [] }, ['list', 'p:value']], read)
  end

  def test_a_sqlite_uri_keeps_its_query_after_the_worker_suffix
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'app_test.sqlite3')
      File.write(template, 'rows')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, "file:#{template}?mode=rw")
      engine.prepare
      engine.claim(1, [engine])
      engine.provision(0)
      name = engine.name(0)

      assert_equal(["file:#{template}#{name[/[-_]0/]}?mode=rw", 'rows', 'rows'],
                   [name, File.read(template), File.read(SQLite.path(name))])
    end
  end

  def test_redis_key_positions_follow_the_servers_description
    spec = Isolation::Redis::KeyPositions::Spec

    found = { get: [spec.new(1, 1, 1), 2], mset: [spec.new(1, -1, 2), 5], blpop: [spec.new(1, -2, 1), 4],
              ping: [spec.new(0, 0, 0), 1] }.transform_values { |rule, size| rule.positions(size) }

    assert_equal({ get: [1], mset: [1, 3], blpop: [1, 2], ping: [] }, found)
  end

  # Two servers may have different commands, and one that lacks a command may load a module with it.
  def test_redis_key_positions_are_those_of_the_server
    known = []
    link = ->(_command, _info, name) { known.include?(name) ? [[name.downcase, -4, [], 1, 1, 1]] : [nil] }
    positions, others = Array.new(2) { Isolation::Redis::KeyPositions.new(link) }
    command = %w[JSON.SET document $ 1]

    assert_empty(positions.of(command))
    known << 'JSON.SET'

    assert_equal([[1], [1]], [others.of(command), positions.of(command)])
  end
end
