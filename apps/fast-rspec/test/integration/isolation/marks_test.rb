# frozen_string_literal: true

require 'English'
require 'rbconfig'
require_relative 'clones_helper'

# Whose a database is that goes by the name of a clone.
# rubocop:disable-next Metrics/AbcSize, Metrics/ClassLength, Metrics/MethodLength -- a test here is a scenario told from start to end
class MarksTest < Minitest::Test
  include ClonesHelper

  def config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys

  def clones(name, run: nil) = Array.new(2) { |id| [id, clone_name(name, id, run: run)] }.to_h

  def names = run_workers(workers: 2) { current_database }

  # Yields a connection to the server that no clone is in the way of.
  def on_server(config)
    Object.const_set(:Server, Class.new(ActiveRecord::Base)) unless defined?(Server)
    Server.establish_connection(config.merge('database' => config['adapter'] == 'postgresql' ? 'postgres' : nil))
    yield Server.connection
  ensure
    Server.remove_connection
  end

  # In the place of whatever has the name, by means that fast_rspec knows nothing of, and with a row.
  def somebody_makes(config, name)
    if config['adapter'] == 'sqlite3'
      FileUtils.rm_f(name)
      SQLite3::Database.new(name) { |database| database.execute('CREATE TABLE orders (name)') }
      SQLite3::Database.new(name) { |database| database.execute("INSERT INTO orders VALUES ('precious')") }
    else
      on_server(config) do |connection|
        connection.execute("DROP DATABASE #{connection.quote_column_name(name)}")
        connection.execute("CREATE DATABASE #{connection.quote_column_name(name)}")
      end
      connect_other(config, name)
      create_orders(Other.connection)
      Other.remove_connection
    end
  end

  # What loading a dump of a clone leaves, `pg_dump -C` or `mysqldump --databases --routines`: the
  # database is another one, and has the same mark. A file is copied.
  def restore(config, name)
    if config['adapter'] == 'sqlite3'
      FileUtils.cp(name, 'dump')
      FileUtils.rm(name)
      FileUtils.cp('dump', name)
      SQLite3::Database.new(name) { |database| database.execute('CREATE TABLE orders (name)') }
      return SQLite3::Database.new(name) { |database| database.execute("INSERT INTO orders VALUES ('precious')") }
    end

    mark = on_server(config) { |connection| mark_of(connection, name) }
    somebody_makes(config, name)
    on_server(config) { |connection| connection.execute(mark) }
  end

  # As the SQL that makes it.
  def mark_of(connection, name)
    if connection.adapter_name == 'PostgreSQL'
      comment = connection.select_value("SELECT shobj_description(oid, 'pg_database') FROM pg_database " \
                                        "WHERE datname = #{connection.quote(name)}")
      "COMMENT ON DATABASE #{connection.quote_column_name(name)} IS #{connection.quote(comment)}"
    else
      procedure = "#{connection.quote_column_name(name)}.`fast_rspec_copy`"
      connection.select_rows("SHOW CREATE PROCEDURE #{procedure}").first[2].sub('`fast_rspec_copy`', procedure)
    end
  end

  ENGINES.each do |engine|
    define_method(:"test_a_#{engine}_clone_that_somebody_has_restored_from_a_dump_is_theirs") do
      runs, rows, template = in_project do
        template(engine, "frs_dumped_#{engine}_test")
        database = config
        killed_run # SQLite's clones do not outlive another
        restore(database, clone_name(database['database'], 1))
        [Array.new(2) { names }, rows_of(database, clone_name(database['database'], 1)), database['database']]
      end

      assert_equal(['precious'], rows)
      assert_equal([clones(template, run: 2)] * 2, runs)
    end

    # Rails' own `parallelize` in another checkout does it, or a person.
    define_method(:"test_a_#{engine}_database_that_somebody_makes_while_the_tests_run_is_theirs") do
      runs, rows, template = in_project do
        template(engine, "frs_meanwhile_#{engine}_test")
        database = config
        first = run_workers(workers: 2) do
          name = current_database
          ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
          somebody_makes(database, name) if FastRspec::Runner.worker_id == 1
          name
        end
        [[first, names, names], rows_of(database, clone_name(database['database'], 1)), database['database']]
      end

      assert_equal(['precious'], rows)
      assert_equal([clones(template), *[clones(template, run: 2)] * 2], runs)
    end

    # What `db:test:prepare` does. The clone is the test's to replace, and stays ours.
    define_method(:"test_a_#{engine}_clone_that_a_test_makes_again_is_still_a_clone") do
      runs, template, left = in_project do
        template(engine, "frs_again_#{engine}_test")
        runs = Array.new(2) do
          run_workers(workers: 2) do
            name = current_database
            ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
            FastRspec::Runner.worker_id.zero? ? make_again : make_again_in_a_subprocess
            name
          end
        end
        [runs, config['database'], Dir["#{config['database']}[-_]*"]]
      end

      assert_equal([clones(template)] * 2, runs)
      assert_empty(left)
    end
  end

  def make_again
    ActiveRecord::Tasks::DatabaseTasks.root = Dir.pwd
    ActiveRecord::Tasks::DatabaseTasks.purge(ActiveRecord::Base.connection_db_config)
  end

  # One that has fast_rspec in it, as an app has by its Gemfile. There the Railtie calls `resume`.
  def make_again_in_a_subprocess
    File.write('again.rb', <<~RUBY)
      require 'fast_rspec/base'
      require 'active_record'
      FastRspec::Isolation::Databases::Remade.resume
      ActiveRecord::Base.configurations = { 'test' => #{config.inspect} }
      ActiveRecord::Base.establish_connection(:test)
      ActiveRecord::Tasks::DatabaseTasks.root = Dir.pwd
      ActiveRecord::Tasks::DatabaseTasks.purge(ActiveRecord::Base.connection_db_config)
    RUBY
    library = $LOAD_PATH.grep(%r{fast-rspec/lib}).flat_map { |path| ['-I', path] }
    system({ 'RAILS_ENV' => 'test' }, RbConfig.ruby, *library, 'again.rb') || raise('the subprocess has failed')
  end

  # Names, and what tells that it is the same database and none made anew by that name.
  def clones_of_a_run
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    Process.wait(fork do
      seen = run_workers(workers: 2) { [current_database, identity_of_database, User.count, User.create!.id] }
      File.write('seen', Marshal.dump(seen))
      exit!(0)
    end)
    Marshal.load(File.binread('seen')) # rubocop:disable Security/MarshalLoad -- our own child
  end

  def identity_of_database
    case User.connection.adapter_name
    when 'PostgreSQL'
      User.connection.select_value('SELECT oid FROM pg_database WHERE datname = current_database()')
    when 'SQLite' then File.stat(config['database']).ino
    else # of a table that is not written to, as letting ids start over counts as well
      User.connection.select_value('SELECT create_time FROM information_schema.tables ' \
                                   "WHERE table_schema = database() AND table_name = 'ar_internal_metadata'").to_s
    end
  end

  # What a server says of itself is not the same after a restart; its databases are.
  module Restarted
    def server_id(session) = File.exist?('restarted') ? [*super, 'restarted'] : super
  end

  SERVERS.each do |server|
    define_method(:"test_every_run_uses_the_#{server}_clones_of_the_first") do
      runs = in_project do
        template(server, "frs_reused_#{server}_test")
        engine = FastRspec::Isolation::Databases.engine_for(config['adapter'])
        engine.singleton_class.prepend(Restarted)
        runs = Array.new(3) { clones_of_a_run }
        FileUtils.touch('restarted')
        [*runs, clones_of_a_run]
      end

      assert_equal(clones("frs_reused_#{server}_test"), runs.first.transform_values(&:first))
      assert_equal([runs.first] * 4, runs)
      assert_equal([[0, 1]], runs.first.values.map { |seen| seen.last(2) }.uniq)
    end
  end

  # Those with a name of ours are deleted after each run, and made by that name again. One with a name of the
  # user's stays.
  def test_every_run_uses_the_sqlite_clones_of_the_first
    ours, named = in_project do
      template('sqlite', 'frs_reused_test')
      ours = Array.new(3) { [clones_of_a_run.transform_values(&:first), Dir['frs_reused_test.sqlite3?*']] }
      name_by_worker(config, 'frs_reused_test')
      [ours, Array.new(3) { clones_of_a_run[1].first(2) }]
    end

    assert_equal([[clones('frs_reused_test.sqlite3'), []]] * 3, ours)
    assert_equal('frs_reused_test2.sqlite3', named.first.first)
    assert_equal(1, named.uniq.size)
  end

  # The names would be lost for good, one set with every run.
  def test_a_database_that_is_made_by_somebody_else_is_mentioned_at_the_end
    _out, err = capture_subprocess_io do
      in_project do
        template('postgres', 'frs_lost_test')
        database = config
        ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
        pid = fork do
          run_workers(workers: 2) do
            name = current_database
            ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
            somebody_makes(database, name) if FastRspec::Runner.worker_id == 1
          end
          exit
        end
        Process.wait(pid)
      end
    end

    said = err.lines.grep(/frs_lost_test/)

    assert_equal(1, said.size, err)
    assert_match(/#{clone_name('frs_lost_test', 1)} had been a worker's copy.*the next run takes other/, said.first)
  end

  # A copy for a worker that did not exist yet, made of another worker's by hand.
  def test_a_copy_of_a_named_sqlite_clone_is_theirs
    message, rows, used = in_project do
      template('sqlite', 'frs_third_test')
      name_by_worker(config, 'frs_third_test')
      run_workers(workers: 2)
      FileUtils.cp('frs_third_test2.sqlite3', 'frs_third_test3.sqlite3')
      with_other_database(config, 'frs_third_test3.sqlite3') { |connection| create_orders(connection) }
      used = run_workers(workers: 3) { current_database }
      ActiveRecord::Base.connection.add_column(:users, :email, :string)
      [refusal { run_workers(workers: 3) }, rows_of(config, 'frs_third_test3.sqlite3'), used[2]]
    end

    assert_equal(['precious'], rows)
    assert_equal('frs_third_test3.sqlite3', used)
    assert_match(/frs_third_test3.sqlite3, .* is not up to date.*fast_rspec did not make it/m, message)
  end

  # `kill -9`, or the memory of the machine is full. Such a database would be in the way for good.
  SERVERS.each do |server|
    define_method(:"test_a_#{server}_run_that_ends_while_it_makes_clones_leaves_none_without_a_mark") do
      runs, left = in_project do
        template(server, "frs_early_#{server}_test")
        unmarked = -> { existing(ActiveRecord::Base.connection).grep(/frs_early_#{server}_test_run|_unfinished_/) }
        before = unmarked.call # other tests stop a run as well
        engine = FastRspec::Isolation::Databases.engine_for(server == 'mysql' ? 'trilogy' : server)
        engine.singleton_class.prepend(EndEarly)
        refusal { run_workers(workers: 2) }
        FileUtils.touch('ended')
        [Array.new(2) { names }, unmarked.call - before]
      end

      assert_equal([clones("frs_early_#{server}_test")] * 2, runs)
      assert_empty(left)
    end
  end

  # A database is there, and its mark is not.
  module EndEarly
    def sign(...) = File.exist?('ended') ? super : exit!(1)
  end

  # Starts so many runs at once, for none of which the system has a place for temporary files, and returns
  # what their workers had and the messages. A process for each, which ends as a run does.
  def runs_without_a_place_for_a_lock(count)
    File.write('no_directory', '')
    place = File.expand_path('no_directory')
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    runs = Array.new(count) do |run|
      fork do
        Etc.define_singleton_method(:systmpdir) { place }
        $stderr.reopen("said#{run}")
        srand(1) # `--seed 1` for both
        work = lambda do |_|
          User.create!
          FileUtils.touch("begun#{run}_#{FastRspec::Runner.worker_id}")
          1000.times { Dir['begun*'].size < count * 2 && sleep(0.01) }
        end
        results = run_workers(workers: 2, units: 2, work: work) { [current_database, User.count] }
        File.binwrite("run#{run}", Marshal.dump(results))
        exit
      end
    end
    runs.each { |pid| Process.wait(pid) }
    Array.new(count) do |run|
      said = File.read("said#{run}")
      raise "the run has failed: #{said}" unless File.exist?("run#{run}")

      [Marshal.load(File.binread("run#{run}")), said] # rubocop:disable Security/MarshalLoad -- our own child's
    end
  end

  ENGINES.each do |engine|
    define_method(:"test_two_#{engine}_runs_without_a_place_for_a_lock_share_nothing") do
      runs, left = in_project do
        template(engine, "frs_placeless_#{engine}_test")
        runs = runs_without_a_place_for_a_lock(2)
        there = engine == 'sqlite' ? Dir['*.sqlite3*'] : existing(ActiveRecord::Base.connection)
        [runs, there.grep(/frs_placeless_#{engine}/)]
      end
      results, said = runs.transpose
      databases, users = results.flat_map(&:values).transpose

      assert_equal(4, databases.uniq.size)
      assert_equal([1], users.uniq)
      assert_equal(1, left.size, left)
      next assert_equal(['', ''], said) if engine == 'sqlite' # whose copies last for one run anyway

      said.each { |message| assert_match(/no place for the lock .*no_directory.* that no other uses, frs_pl/, message) }
    end
  end

  def test_a_run_on_databases_named_in_database_yml_without_a_place_for_a_lock_is_told
    results, said = in_project do
      template('sqlite', 'frs_told_test')
      name_by_worker(config, 'frs_told_test')
      runs_without_a_place_for_a_lock(1).first
    end

    assert_equal(%w[frs_told_test.sqlite3 frs_told_test2.sqlite3], results.values.map(&:first).sort)
    assert_match(/no place for the lock .* Should another be using frs_told_test.sqlite3, as TEST_ENV_NUMBER/, said)
  end

  def test_two_runs_on_databases_named_in_database_yml_are_told
    _out, err = capture_subprocess_io do
      in_project do
        beside_another_run('sqlite', 'frs_both_test') { run_workers(workers: 2, units: 2) }
      end
    end

    assert_match(/another run is using frs_both_test.sqlite3, frs_both_test2.sqlite3 at the same time/, err)
  end

  # Yields while a run is going on whose tests have made a table, and returns what the block does. The
  # other run goes on afterwards, on the database that it has.
  def beside_another_run(engine, name)
    template(engine, name)
    name_by_worker(config, name)
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    # A process for each, as a lock belongs to one and those that it forks.
    Process.wait(fork { run_workers(workers: 2) && exit!(0) })
    first = fork do
      work = lambda do |_|
        User.connection.create_table(:"made_#{FastRspec::Runner.worker_id}")
        FileUtils.touch("begun#{FastRspec::Runner.worker_id}")
        sleep(0.01) until File.exist?('told')
        User.create!
      end
      outcome = refusal { run_workers(workers: 2, units: 2, work: work) }
      File.write('first', outcome.to_s)
      exit!(0)
    end
    sleep(0.01) until File.exist?('begun0') && File.exist?('begun1')
    yield
  ensure
    FileUtils.touch('told')
    Process.wait(first) if first
  end

  ENGINES.each do |engine|
    define_method(:"test_a_#{engine}_database_that_another_run_is_using_is_not_renewed") do
      used, outdated, missing, first = in_project do
        name = "frs_beside_#{engine}_test"
        results = beside_another_run(engine, name) do
          used = run_workers(workers: 2, units: 2) { [current_database, User.connection.tables.grep(/made/)] }
          missing = refusal { run_workers(workers: 3) }
          ActiveRecord::Base.connection.execute("INSERT INTO schema_migrations (version) VALUES ('2')")
          [used, refusal { run_workers(workers: 2) }, missing]
        end
        [*results, File.read('first')]
      end

      assert_equal([['made_1']], [used[1].last])
      assert_match(/_test2.* is not up to date. It lacks .*Another run is using the databases/m, outdated)
      assert_match(/_test3.* is not there.\nAnother run is using the databases/, missing)
      assert_empty(first)
    end
  end

  # In a process that lives on, such as a watcher's, which must not keep others waiting.
  def test_a_run_that_cannot_make_the_named_databases_lets_others_go_on
    waited = in_project do
      template('sqlite', 'frs_stuck_test')
      name_by_worker(config, 'frs_stuck_test')
      File.write('frs_stuck_test2.sqlite3', 'no database at all, and not ours either' * 10)
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      other = fork do # before there is a lock that it would inherit
        sleep(0.01) until File.exist?('go')
        run_workers(workers: 2) && exit!(0)
      end
      message = refusal { run_workers(workers: 2) }
      FileUtils.cp('frs_stuck_test.sqlite3', 'frs_stuck_test2.sqlite3')
      FileUtils.touch('go')
      waited = 100.times.find { sleep(0.1) && Process.wait(other, Process::WNOHANG) }
      Process.kill('KILL', other) unless waited
      [message[/cannot be read/], !waited.nil?]
    end

    assert_equal(['cannot be read', true], waited)
  end

  # The one that began first may be the first to end.
  def test_a_run_has_shared_databases_to_itself_when_no_other_is_left
    runs = FastRspec::Isolation::Databases::Runs
    alone = in_project do
      identity = ['a server', Dir.pwd]
      run = lambda do |name|
        fork do
          File.write("alone_#{name}", runs.alone?(identity).to_s)
          runs.share(identity)
          FileUtils.touch("shares_#{name}")
          sleep(0.01) until File.exist?("end_#{name}")
          exit!(0)
        end
      end
      start = lambda do |name|
        pid = run.call(name)
        sleep(0.01) until File.exist?("shares_#{name}")
        pid
      end
      finish = lambda do |name, pid|
        FileUtils.touch("end_#{name}")
        Process.wait(pid)
      end
      first = start.call('first')
      second = start.call('second')
      finish.call('first', first)
      third = start.call('third')
      finish.call('second', second)
      finish.call('third', third)
      finish.call('last', start.call('last'))
      %w[first second third last].map { |name| File.read("alone_#{name}") }
    end

    assert_equal(%w[true false false true], alone)
  end
end
