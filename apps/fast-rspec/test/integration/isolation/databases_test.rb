# frozen_string_literal: true

require_relative 'helper'
require 'stringio'
require 'timeout'

# rubocop:disable-next Metrics/ClassLength, Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class DatabasesIsolationTest < Minitest::Test
  include IsolationHelper

  def isolated_run(config, pool: :fork)
    in_project do
      config ? create_database(config) : connect_sqlite
      define_users
      User.create!(name: 'seed')
      run_workers(pool: pool, work: lambda { |unit|
        User.create!(name: "#{FastRspec::Runner.worker_id} #{unit}") && sleep(0.02)
      }) do
        [ActiveRecord::Base.connection_db_config.database, User.order(:id).pluck(:name).map do |n|
          n[/\A(seed|\d)/]
        end.uniq]
      end
    end
  end

  def connect_sqlite(database = 'app_test.sqlite3')
    load_active_record
    ActiveRecord::Base.configurations = { 'test' => { 'adapter' => 'sqlite3', 'database' => database } }
    ActiveRecord::Base.establish_connection(:test)
  end

  def assert_isolated(name, results)
    assert_equal((0...IsolationHelper::WORKERS).to_a, results.keys.sort)
    results.each do |id, (database, authors)|
      assert_equal("#{name}#{separator_for}#{id}", File.basename(database))
      assert_equal([], authors - ['seed', id.to_s])
      assert_includes(authors, 'seed')
    end
  end

  def separator_for
    require 'active_record/version'
    separator
  end

  # Our own handlers come after that of the test.
  def test_a_worker_that_does_not_get_through_its_exit_handlers_leaves_no_database
    left = in_project do
      connect_sqlite
      define_users
      run_workers(workers: 2, units: 2, work: lambda { |_|
        User.create!(name: 'x') && at_exit { exit!(true) }
        sleep 0.1
        nil
      })
      Dir['*.sqlite3*']
    end

    assert_equal ['app_test.sqlite3'], left
  end

  %i[fork thread].each do |pool|
    define_method(:"test_postgresql_#{pool}") do
      assert_isolated('frs_pg_test', isolated_run(postgres('frs_pg_test'), pool: pool))
    end

    define_method(:"test_mysql_#{pool}") do
      assert_isolated('frs_my_test', isolated_run(mysql('frs_my_test'), pool: pool))
    end

    define_method(:"test_sqlite_#{pool}") do
      assert_isolated('app_test.sqlite3', isolated_run(nil, pool: pool))
    end

    define_method(:"test_in_memory_sqlite_keeps_the_schema_#{pool}") do
      results = in_project do
        connect_sqlite(':memory:')
        define_users
        User.create!(name: 'seed')
        run_workers(pool: pool, work: ->(_) { User.create! }) { User.where(name: 'seed').count }
      end

      assert_equal([1], results.values.uniq)
    end

    # One that a model has connected to while the suite was loaded, one of a model that a test connects, and
    # two that a test opens itself.
    define_method(:"test_databases_in_memory_are_private_#{pool}") do
      results = in_project do
        connect_sqlite(':memory:')
        define_users
        early, late = Array.new(2) { |i| Class.new(ActiveRecord::Base) { define_singleton_method(:name) { "Own#{i}" } } }
        own = { adapter: 'sqlite3', database: ':memory:' }
        early.establish_connection(own)
        early.connection.create_table(:logs)
        run_workers(pool: pool) do
          late.establish_connection(own)
          adapters = Array.new(2) { ActiveRecord::ConnectionAdapters::SQLite3Adapter.new(own) }
          adapters.each { |adapter| adapter.create_table(:notes) }
          connections = [User, early, late].map(&:connection) + adapters
          connections.map { |connection| connection.tables & %w[users logs notes] }
        end
      end

      assert_equal([[%w[users], %w[logs], [], %w[notes], %w[notes]]], results.values.uniq)
    end
  end

  # Active Record 8.1 does so every 20 seconds with what is idle in a pool. PostgreSQL makes no clone while
  # somebody is connected to the template.
  { 'postgres' => 'frs_pg_test', 'mysql' => 'frs_my_test' }.to_a.product(%i[fork thread]).each do |(server, name), pool|
    define_method(:"test_the_reaper_finds_nothing_to_connect_again_#{server}_#{pool}") do
      connected = in_project do
        create_database(send(server, name))
        define_users
        ActiveRecord::Base.release_connection if pool == :thread
        FastRspec::Isolation::Databases.singleton_class.prepend(Module.new do
          def disconnect
            super
            ActiveRecord::Base.release_connection
            pools = ActiveRecord::Base.connection_handler.connection_pool_list(:all)
            pools.each { |known| known.preconnect if known.respond_to?(:preconnect) }
            File.write('connected', pools.sum { |known| known.connections.count(&:connected?) }, mode: 'a')
          end
        end)
        run_workers(pool: pool) { User.create! }
        File.read('connected')
      end

      assert_match(/\A0+\z/, connected)
    end
  end

  # As when a suite has it in a variable: it opens again by itself, whether it was given back or not.
  %i[fork thread].each do |pool|
    define_method(:"test_a_connection_that_the_parent_goes_on_using_is_closed_again_#{pool}") do
      open = in_project do
        create_database(postgres('frs_pg_test'))
        define_users
        kept = ActiveRecord::Base.connection
        ActiveRecord::Base.release_connection
        FastRspec::Isolation::Databases.singleton_class.prepend(Module.new do
          define_method(:disconnect) do
            kept.select_value('SELECT 1')
            super()
            File.write('open', "#{kept.connected?}\n", mode: 'a')
          end
        end)
        2.times { run_workers(pool: pool) { User.create! } }
        File.readlines('open', chomp: true).uniq
      end

      assert_equal(%w[false], open)
    end
  end

  def test_databases_in_memory_that_share_a_cache_are_one
    results = in_project do
      require 'sequel'
      shared = 'file:frs_shared?mode=memory&cache=shared'
      connect_sqlite(shared)
      define_users
      one, other = Array.new(2) { Sequel.sqlite('file::memory:?cache=shared') }
      one.create_table(:logs) { primary_key :id }
      run_workers(units: WORKERS) do
        User.create!
        one[:logs].insert
        again, private = [shared, 'file:frs_shared?mode=memory'].map do |name|
          ActiveRecord::ConnectionAdapters::SQLite3Adapter.new(adapter: 'sqlite3', database: name)
        end
        [again.select_value('SELECT COUNT(*) FROM users'), other[:logs].count, private.tables]
      end
    end

    assert_equal([[1, 1, []]], results.values.uniq)
  end

  def test_sqlite_clones_are_deleted_and_the_template_is_untouched
    files, count = in_project do
      connect_sqlite
      define_users
      run_workers(work: ->(_) { User.create! })
      [Dir['app_test*'].reject { |f| f.end_with?('-wal', '-shm') }, User.count]
    end

    assert_equal(['app_test.sqlite3'], files)
    assert_equal(0, count)
  end

  %i[postgres mysql].each do |server|
    define_method(:"test_#{server}_clones_are_reused_emptied_until_the_schema_changes") do
      config = public_send(server, "frs_#{server}_reuse_test")
      first, second, changed, refitted = in_project do
        create_database(config)
        define_users
        work = ->(_) { User.create! }
        report = -> { [clone_identity, User.count] }
        first = run_workers(work: work, &report)
        second = run_workers(work: ->(_) {}, &report)
        ActiveRecord::Schema.define { add_column :users, :age, :integer }
        changed = run_workers { User.connection.column_exists?(:users, :age) }
        ActiveRecord::Base.connection.execute(REFIT.fetch(server).first)
        [first, second, changed, run_workers { User.connection.select_value(REFIT.fetch(server).last) }]
      end

      assert_equal(first.transform_values(&:first), second.transform_values(&:first))
      assert_equal([0], second.values.map(&:last).uniq)
      assert_equal([true], changed.values.uniq)
      assert_equal([REFITTED.fetch(server)], refitted.values.map(&:to_s).uniq)
    end
  end

  # Schema changes that leave the columns as they are, and what a clone made since shows.
  REFIT = {
    postgres: ['ALTER SEQUENCE users_id_seq INCREMENT BY 5',
               "SELECT seqincrement FROM pg_sequence WHERE seqrelid = 'users_id_seq'::regclass"],
    mysql: ['ALTER TABLE users ADD CONSTRAINT short CHECK (CHAR_LENGTH(name) < 100)',
            'SELECT COUNT(*) FROM information_schema.check_constraints WHERE constraint_schema = database()']
  }.freeze
  REFITTED = { postgres: '5', mysql: '1' }.freeze

  # Changes only when the clone is made anew.
  def clone_identity
    if User.connection.adapter_name == 'PostgreSQL'
      User.connection.select_value('SELECT oid FROM pg_database WHERE datname = current_database()')
    else
      User.connection.select_value('SELECT create_time FROM information_schema.tables ' \
                                   "WHERE table_schema = database() AND table_name = 'ar_internal_metadata'").to_s
    end
  end

  def test_mysql_clones_follow_a_check_that_is_no_longer_enforced
    config = mysql('frs_check_test')
    results = in_project do
      create_database(config)
      define_users
      # MariaDB and MySQL before 8.0.16 always enforce them.
      next unless ActiveRecord::Base.connection.select_value(<<~SQL)
        SELECT 1 FROM information_schema.columns WHERE table_schema = 'information_schema'
          AND table_name = 'TABLE_CONSTRAINTS' AND column_name = 'ENFORCED'
      SQL

      ActiveRecord::Base.connection.execute('ALTER TABLE users ADD CONSTRAINT short CHECK (CHAR_LENGTH(name) < 3)')
      run_workers
      ActiveRecord::Base.connection.execute('ALTER TABLE users ALTER CHECK short NOT ENFORCED')
      run_workers { User.create!(name: 'a long name').persisted? }
    end
    skip 'this server cannot stop enforcing a CHECK' unless results

    assert_equal([true], results.values.uniq)
  end

  # A routine keeps the database as its author wrote it: without quotes, with spaces, in any case
  # the server takes for the same, in the quotes its sql_mode allows.
  def test_mysql_routines_write_to_the_clone_when_they_name_the_template
    config = mysql('frs_routine_test')
    results, template = in_project do
      create_database(config)
      define_users
      connection = ActiveRecord::Base.connection
      folds_case = connection.select_value('SELECT @@lower_case_table_names').to_i.positive?
      database = folds_case ? 'FRS_Routine_Test' : 'frs_routine_test'
      # As text, the name of a clone: it must not keep that clone from being used again.
      connection.execute("CREATE PROCEDURE plain() INSERT INTO #{database} /* seed */ . users (name) " \
                         "VALUES ('frs_routine_test_0')")
      connection.execute("SET SESSION sql_mode = 'ANSI_QUOTES'")
      connection.execute(%(CREATE PROCEDURE ansi() INSERT INTO "#{database}"."users" ("name") VALUES ('ann')))
      results = Array.new(2) do |run|
        sleep 1 if run == 1 # a clone's identity is the second it was made in
        run_workers do
          %w[plain ansi].each { |routine| ActiveRecord::Base.connection.execute("CALL #{routine}()") }
          [User.order(:id).pluck(:name), clone_identity]
        end
      end
      [results, User.count]
    end

    names, = results.flat_map(&:values).transpose

    assert_equal([[%w[frs_routine_test_0 ann]], 0], [names.uniq, template])
    assert_equal(results[0], results[1], 'an unchanged clone is used again')
  end

  def test_mysql_routines_may_prepare_sql_unless_it_names_the_template
    config = mysql('frs_pre-pared_test')
    results, message, template = in_project do
      create_database(config)
      define_users
      connection = ActiveRecord::Base.connection
      connection.execute("SET SESSION sql_mode = 'ANSI_QUOTES'")
      connection.execute('CREATE PROCEDURE run(code TEXT) ' \
                         'BEGIN SET @code = code; PREPARE s FROM @code; EXECUTE s; END')
      connection.execute("SET SESSION sql_mode = ''")
      connection.execute("CREATE PROCEDURE add_ann() CALL run('INSERT INTO users (name) VALUES (''ann'')')")
      results = run_workers do
        ActiveRecord::Base.connection.execute('CALL add_ann()')
        User.pluck(:name)
      end
      connection.execute('DROP PROCEDURE run') # one in another database can prepare it, too
      connection.execute(<<~SQL)
        CREATE PROCEDURE add_bob() CALL run('INSERT INTO "frs_pre-pared_test".users (name) VALUES (1)')
      SQL
      error = assert_raises(FastRspec::Isolation::Error) do
        run_workers { ActiveRecord::Base.connection.execute('CALL add_bob()') }
      end
      [results, error.message, User.count]
    end

    assert_equal([[%w[ann]], 0], [results.values.uniq, template])
    assert_includes message, 'names frs_pre-pared_test in a string, which may be SQL to run'
  end

  def test_mysql_clones_views_triggers_and_generated_columns
    config = mysql('frs_objects_test')
    results = in_project do
      create_database(config)
      define_users
      connection = ActiveRecord::Base.connection
      connection.execute('ALTER TABLE users ADD COLUMN shout VARCHAR(255) AS (UPPER(name)) STORED')
      connection.execute('CREATE VIEW b_names AS SELECT name FROM users')
      connection.execute('CREATE VIEW a_names AS SELECT name FROM b_names')
      connection.execute('CREATE TRIGGER greet BEFORE INSERT ON users ' \
                         'FOR EACH ROW SET NEW.name = CONCAT("hi ", NEW.name)')
      connection.execute("INSERT INTO users (name) VALUES ('ann')")
      # The second run finds the clones of the first: the trigger must not see the seed again.
      Array.new(2) do
        run_workers do
          User.connection.execute("INSERT INTO users (name) VALUES ('bob')")
          User.connection.select_rows('SELECT a.name, shout FROM a_names a JOIN users USING (name) ORDER BY id')
        end
      end
    end

    assert_equal([[['hi ann', 'HI ANN'], ['hi bob', 'HI BOB']]], results.flat_map(&:values).uniq)
  end

  def test_a_busy_postgresql_template_falls_back_to_the_schema_file
    config = postgres('frs_busy_test')
    results = in_project do
      create_database(config)
      FileUtils.mkdir_p('db')
      File.write('db/schema.rb',
                 'ActiveRecord::Schema.define(version: 1) { create_table(:users) { |t| t.string :name } }')
      ActiveRecord::Tasks::DatabaseTasks.db_dir = 'db'
      load './db/schema.rb'
      Object.const_set(:User, Class.new(ActiveRecord::Base))
      require 'pg'
      other = PG.connect(host: config['host'], port: config['port'], user: config['username'],
                         password: config['password'], dbname: config['database'])
      results = run_workers(workers: 2) do
        [ActiveRecord::Base.connection_db_config.database, User.create!.persisted?]
      end
      other.close
      results
    end

    assert_equal([true], results.values.map(&:last).uniq)
    assert_equal(2, results.values.map(&:first).uniq.size)
  end

  def test_a_busy_postgresql_template_with_rows_is_not_replaced_by_its_schema_file
    config = postgres('frs_busy_seeded_test')
    error = in_project do
      create_database(config)
      FileUtils.mkdir_p('db')
      File.write('db/schema.rb',
                 'ActiveRecord::Schema.define(version: 1) { create_table(:users) { |t| t.string :name } }')
      ActiveRecord::Tasks::DatabaseTasks.db_dir = 'db'
      load './db/schema.rb'
      ActiveRecord::Base.connection.execute("INSERT INTO users (name) VALUES ('reference')")
      require 'pg'
      other = PG.connect(host: config['host'], port: config['port'], user: config['username'],
                         password: config['password'], dbname: config['database'])
      begin
        run_workers(workers: 2)
        nil
      rescue StandardError => e
        e.message
      ensure
        other.close
      end
    end

    assert_match(/another session is connected/, error)
  end

  def test_postgresql_names_with_dots
    config = postgres('frs_dots_test')
    counts = in_project do
      create_database(config)
      ActiveRecord::Base.connection.execute('CREATE SCHEMA "tenant.test"')
      ActiveRecord::Base.connection.execute('CREATE TABLE "tenant.test"."user.s" (id SERIAL PRIMARY KEY)')
      count = -> { ActiveRecord::Base.connection.select_value('SELECT COUNT(*) FROM "tenant.test"."user.s"') }
      work = ->(_) { ActiveRecord::Base.connection.execute('INSERT INTO "tenant.test"."user.s" DEFAULT VALUES') }
      [run_workers(work: work, &count), run_workers(&count)]
    end

    assert_equal(12, counts.first.values.sum)
    assert_equal([0], counts.last.values.uniq) # emptied for reuse
  end

  def test_names_from_database_yml_win
    config = postgres('unused')
    results, untouched = in_project do
      create_database(config.merge('database' => 'frs_named_test'))
      define_users
      FileUtils.mkdir_p('config')
      yaml = { 'test' => config.merge('database' => 'NAME') }.to_yaml
      File.write('config/database.yml', yaml.sub('NAME', "frs_named_test<%= ENV['TEST_ENV_NUMBER'] %>"))
      work = ->(_) { User.create! if all_have_begun }
      results = run_workers(work: work) { ActiveRecord::Base.connection_db_config.database }
      [results, run_workers { User.exists? }]
    end

    assert_equal({ 0 => 'frs_named_test', 1 => 'frs_named_test2', 2 => 'frs_named_test3' }, results)
    assert_equal([true], untouched.values.uniq) # what the first run wrote is still there
  end

  def test_a_replica_follows_its_primary_and_a_foreign_database_is_left_alone
    results = in_project do
      load_active_record
      sqlite = { 'adapter' => 'sqlite3', 'database' => 'main_test.sqlite3' }
      ActiveRecord::Base.configurations = { 'test' => {
        'primary' => sqlite, 'replica' => sqlite.merge('replica' => true),
        'legacy' => { 'adapter' => 'sqlite3', 'database' => 'legacy.sqlite3', 'database_tasks' => false }
      } }
      ActiveRecord::Base.establish_connection(:primary)
      define_users
      run_workers do
        ActiveRecord::Base.configurations.configs_for(env_name: 'test', include_hidden: true).to_h { |c| [c.name, c.database] }
      end
    end
    results.each do |id, names|
      expected = "main_test.sqlite3#{separator_for}#{id}"

      assert_equal({ 'primary' => expected, 'replica' => expected, 'legacy' => 'legacy.sqlite3' }, names)
    end
  end

  def test_a_name_the_user_gave_the_primary_wins_over_its_replica
    results = in_project do
      load_active_record
      require 'erb'
      require 'yaml'
      FileUtils.mkdir_p('config')
      File.write('config/database.yml', <<~YAML)
        test:
          primary: { adapter: sqlite3, database: "main_test<%= ENV['TEST_ENV_NUMBER'] %>.sqlite3" }
          replica: { adapter: sqlite3, database: main_test.sqlite3, replica: true }
      YAML
      ActiveRecord::Base.configurations = YAML.safe_load(ERB.new(File.read('config/database.yml')).result)
      ActiveRecord::Base.establish_connection(:primary)
      define_users
      run_workers { ActiveRecord::Base.connection_db_config.database }
    end

    assert_equal({ 0 => 'main_test.sqlite3', 1 => 'main_test2.sqlite3', 2 => 'main_test3.sqlite3' }, results)
  end

  def test_threads_reach_the_databases_of_models_loaded_later
    results = in_project do
      connect_sqlite
      define_users
      ActiveRecord::Base.configurations = { 'test' => {
        'primary' => { 'adapter' => 'sqlite3', 'database' => 'app_test.sqlite3' },
        'other' => { 'adapter' => 'sqlite3', 'database' => 'other_test.sqlite3' }
      } }
      ActiveRecord::Base.establish_connection(:primary)
      load_other = Mutex.new
      work = lambda do |_|
        load_other.synchronize do
          next if defined?(OtherRecord)

          Object.const_set(:OtherRecord, Class.new(ActiveRecord::Base) { self.abstract_class = true })
          OtherRecord.establish_connection(:other)
        end
        sleep 0.02
      end
      run_workers(pool: :thread, work: work) do
        File.basename(OtherRecord.connection.select_rows('PRAGMA database_list').first.last)
      end
    end

    results.each { |id, file| assert_equal("other_test.sqlite3#{separator_for}#{id}", file) }
  end

  def test_the_user_can_switch_it_off
    by_config, by_hook = in_project do
      connect_sqlite
      define_users
      database = -> { ActiveRecord::Base.connection_db_config.database }
      require 'active_support/testing/parallelization'
      File.write('hook.rb', <<~RUBY)
        ActiveSupport::Testing::Parallelization.after_fork_hook do |worker|
          ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: "mine_\#{worker}")
        end
      RUBY
      load './hook.rb'
      by_hook = run_workers(&database)
      ActiveSupport::Testing::Parallelization.after_fork_hooks.clear
      FastRspec.configuration.disable(:databases)
      [run_workers(&database), by_hook]
    end

    assert_equal(['app_test.sqlite3'], (by_config.values + by_hook.values).uniq)
  end

  # Its tests fail by themselves; those that need no database pass without a server, as they
  # do in a serial run.
  def test_an_unreachable_server_leaves_the_run_alone
    _out, err = capture_subprocess_io do
      in_project do
        load_active_record
        require 'sequel'
        nowhere = { 'adapter' => 'trilogy', 'host' => '127.0.0.1', 'port' => 1, 'database' => 'app_test' }
        ActiveRecord::Base.configurations = { 'test' => nowhere }
        ActiveRecord::Base.establish_connection(:test)
        Sequel.connect(adapter: 'trilogy', host: '127.0.0.1', port: 1, database: 'other_test', test: false)
        run_workers
      end
    end

    %w[app_test other_test].each { |name| assert_match(/workers share #{name}, which cannot be reached: ./, err) }
  end

  # What a unit that failed has written is not there when it runs again.
  %i[fork thread].product(%i[postgres mysql sqlite]).each do |pool, engine|
    define_method(:"test_a_second_run_gets_a_clean_#{engine}_database_#{pool}") do
      config = send(engine, 'frs_again_test') unless engine == :sqlite
      in_project do
        config ? create_database(config) : connect_sqlite
        define_users
        work = lambda do |unit|
          again = File.exist?("ran#{unit}")
          FileUtils.touch("ran#{unit}")
          raise "#{User.count} rows left" if again && User.any?

          User.create!
          raise 'at first' if unit == 3 && !again
        end
        run_workers(pool: pool, work: work)

        assert_path_exists('ran3')
      end
    end
  end

  def test_a_worker_that_replaces_a_crashed_one_gets_a_clean_database
    crashed, strays = in_project do
      connect_sqlite
      define_users
      own = 0 # in this process
      work = lambda do |unit|
        User.create!
        own += 1
        next unless unit.zero? && !File.exist?('crashed')

        FileUtils.touch('crashed')
        exit!(1)
      end
      run_workers(workers: 2, work: work) { File.write('strays', "#{User.count - own}\n", mode: 'a') }
      [File.exist?('crashed'), File.readlines('strays', chomp: true).uniq]
    end

    assert_equal([true, ['0']], [crashed, strays])
  end

  # The previous failure pulls the last group ahead of the middle one. Its worker cannot go back in order.
  SQLITE_HANDOFF_SPEC = <<~'RUBY'
    wait_for = ->(path) { Timeout.timeout(10) { sleep(0.01) until File.exist?(path) } }
    record = lambda do |phase|
      id = FastRspec::Runner.worker_id
      db = File.basename(User.connection_db_config.database)
      File.write('phases', "#{phase} #{Process.pid} #{id} #{db} #{User.count}\n", mode: 'a')
    end

    RSpec.configure do |config|
      config.example_status_persistence_file_path = 'status.txt'
      config.after(:suite) { record.call('hook') }
    end

    RSpec.describe('anchor') do
      it('stays busy until the replacement uses the database') do
        record.call('anchor')
        FileUtils.touch('anchor-started')
        wait_for.call('successor-finished')
        record.call('anchor-finished')
      end
    end

    RSpec.describe('successor') do
      it('starts clean and keeps its database while it works') do
        db = User.connection_db_config.database
        original = File.stat(db)
        record.call('successor')
        User.create!(name: 'successor')
        sleep 0.1
        raise 'the in-use database was replaced' unless File.stat(db).ino == original.ino
        raise 'the successor lost its data' unless User.pluck(:name) == ['successor']

        record.call('finished')
        FileUtils.touch('successor-finished')
      end
    end

    RSpec.describe('previous failure') do
      it('leaves data that the replacement must not see') do
        wait_for.call('anchor-started')
        User.create!(name: 'retiring worker')
        record.call('retiring')
      end
    end
  RUBY

  def test_a_parked_rspec_worker_hands_off_its_sqlite_database_until_teardown
    phases, clones = in_project do
      connect_sqlite
      define_users
      run_sqlite_handoff_spec
      [File.readlines('phases', chomp: true).map(&:split), Dir['app_test.sqlite3_*']]
    end

    assert_sqlite_handoff(phases)
    assert_empty clones
  end

  # Two runs at once may both clear their files between tests.
  def test_each_worker_of_each_run_has_its_own_active_storage_root
    services = Array.new(2) { storage_roots_of_workers }.flat_map(&:values)

    services.each { |default, again, _named| assert_equal(default, again) }
    services.flat_map { |default, _again, named| [default, named] }.tap do |roots|
      assert_equal(roots, roots.grep(%r{\Atmp/(?:storage|local)/\.fast_rspec-\h+-w\d\z}).uniq)
    end
  end

  def storage_roots_of_workers
    in_project do
      require 'active_support'
      Object.const_set(:ActiveStorage, Module.new)
      disk = Struct.new(:root)
      service = disk.new('tmp/storage')
      registry = { test: service, local: disk.new('tmp/local') } # fetched from, as Active Storage's registry is
      ActiveSupport.run_load_hooks(:active_storage_blob, Struct.new(:service, :services).new(service, registry))
      run_workers { [service.root, registry.fetch(:test).root, registry.fetch(:local).root] }
    end
  end

  def test_rails_own_setup_does_not_add_a_second_suffix
    results = in_project do
      connect_sqlite
      define_users
      require 'active_record/test_databases'
      run_workers do
        ActiveRecord::TestDatabases.create_and_load_schema(FastRspec::Runner.worker_id, env_name: 'test')
        ActiveRecord::Base.connection_db_config.database
      end
    end

    results.each { |id, name| assert_equal("app_test.sqlite3#{separator_for}#{id}", name) }
  end

  def test_sequel
    results = in_project do
      require 'sequel'
      file = Sequel.connect(adapter: 'sqlite', database: 'app_test.sqlite3')
      memory = Sequel.sqlite
      other_memory = Sequel.sqlite
      [file, memory].each { |db| db.create_table(:users) { primary_key :id } }
      other_memory.create_table(:posts) { primary_key :id }
      run_workers(work: ->(_) { [file, memory].each { |db| db[:users].insert } && other_memory[:posts].insert }) do
        [File.basename(file.opts[:database]), file[:users].count, memory[:users].count, other_memory[:posts].count]
      end
    end

    assert_equal([12, 12, 12], [1, 2, 3].map { |column| results.values.sum { |row| row[column] } })
    assert_equal(3, results.values.map(&:first).uniq.size)
  end

  private

  def run_sqlite_handoff_spec
    require 'rspec/core'
    FastRspec.configuration.workers = 2
    FastRspec.configuration.pool = :fork
    File.write('handoff_spec.rb', SQLITE_HANDOFF_SPEC)
    File.write('status.txt', <<~STATUS)
      example_id            | status | run_time |
      --------------------- | ------ | -------- |
      ./handoff_spec.rb[3:1] | failed | 1 second |
    STATUS
    options = RSpec::Core::ConfigurationOptions.new(%w[--order defined handoff_spec.rb])
    runner = RSpec::Core::Runner.new(options)
    runner.parallel = true
    output = StringIO.new

    assert_equal 0, Timeout.timeout(30) { runner.run(output, output) }, output.string
    assert_includes output.string, '3 examples, 0 failures'
  end

  def assert_sqlite_handoff(phases)
    assert_equal %w[anchor retiring successor finished anchor-finished hook hook hook], phases.map(&:first)
    anchor, retiring, successor, finished, _anchor_finished, *hooks = phases
    participants = [anchor, retiring, successor].map { |row| row[1..3] }

    assert_equal 3, participants.map(&:first).uniq.size
    assert_equal retiring[2..3], successor[2..3], 'the replacement took a different database slot'
    refute_equal anchor[3], successor[3], 'the still-active worker must have its own clone'
    assert_equal "app_test.sqlite3_#{successor[2]}", successor[3]
    assert_equal %w[1 0 1], [retiring, successor, finished].map(&:last)
    assert_equal successor[1..3], finished[1..3]
    assert_equal participants.sort, hooks.map { |row| row[1..3] }.sort, 'each original process must query its own slot'
  end
end
