# frozen_string_literal: true

require 'English'
require_relative 'clones_helper'

# Whose databases are touched, and when a clone may be used again.
# rubocop:disable-next Metrics/ClassLength, Metrics/MethodLength -- a test here is a scenario told from start to end
class ClonesTest < Minitest::Test
  include ClonesHelper

  ENGINES.each do |engine|
    # Rails' own workers leave databases by the very names that ours have, and so may anybody.
    define_method(:"test_a_#{engine}_database_that_we_did_not_make_is_left_alone") do
      results, rows, expected = in_project do
        template(engine, "frs_taken_#{engine}_test")
        config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
        name = clone_name(config['database'], 1)
        with_other_database(config, name) { |connection| create_orders(connection) }
        runs = Array.new(2) { run_workers(workers: 2) { [current_database, User.create!.id] } }
        [runs, rows_of(config, name), Array.new(2) { |id| [id, [clone_name(config['database'], id, run: 2), 1]] }.to_h]
      end

      assert_equal(['precious'], rows)
      assert_equal([expected, expected], results)
    end

    # app_test and app_test_1, two databases of one application: a clone of the first has the name of the second.
    define_method(:"test_a_#{engine}_clone_never_has_the_name_of_another_template") do
      results, rows = in_project do
        template(engine, "frs_named_#{engine}_test")
        config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
        shard = clone_name(config['database'], 1)
        with_other_database(config, shard) { |connection| create_orders(connection) }
        other = config.merge('database' => shard)
        ActiveRecord::Base.configurations = { 'test' => { 'primary' => config, 'shard' => other } }
        ActiveRecord::Base.establish_connection(:primary)
        Object.const_set(:Order, Class.new(ActiveRecord::Base) { def self.name = 'Order' })
        Order.establish_connection(:shard)
        results = run_workers(workers: 2) do
          User.create!
          Order.create!(name: FastRspec::Runner.worker_id.to_s)
          [User.count, Order.order(:id).pluck(:name)]
        end
        [results, rows_of(config, shard)]
      end

      assert_equal({ 0 => [1, %w[precious 0]], 1 => [1, %w[precious 1]] }, results)
      assert_equal(['precious'], rows)
    end

    define_method(:"test_a_#{engine}_database_named_for_a_worker_is_used_but_never_replaced") do
      messages, complete, rows = in_project do
        name = "frs_mine_#{engine}_test"
        template(engine, name)
        ActiveRecord::Base.connection.execute("INSERT INTO schema_migrations (version) VALUES ('20260101')")
        config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
        name_by_worker(config, name)
        mine = config['database'].sub('_test', '_test2')
        with_other_database(config, mine) { |connection| create_orders(connection) }
        empty = refusal { run_workers(workers: 2) }
        Other.establish_connection(config.merge('database' => mine))
        ActiveRecord::Base.connection.tables.each { |table| copy_table(Other.connection, table) }
        behind = refusal { run_workers(workers: 2) }
        Other.connection.execute("INSERT INTO schema_migrations (version) VALUES ('1'), ('20260101')")
        complete = run_workers(workers: 2) { [current_database, User.create! && User.count] }
        [[empty, behind], complete, rows_of(config, mine)]
      end

      assert_equal(['precious'], rows)
      assert_match(/_test2.* is not up to date. It lacks .*\n.*\n?.*fast_rspec did not make it/, messages.first)
      assert_match(/schema_migrations .*1.*\n.*fast_rspec did not make it/, messages.last)
      assert_equal([1, 1], complete.values.map(&:last))
      assert_match(/_test2/, complete[1].first)
    end

    define_method(:"test_a_#{engine}_database_that_we_made_under_the_users_name_is_kept_up_to_date") do
      results = in_project do
        name = "frs_ours_#{engine}_test"
        template(engine, name)
        config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
        name_by_worker(config, name)
        report = -> { [current_database, User.connection.columns('users').map(&:name), User.create! && User.count] }
        first = run_workers(workers: 2, &report)
        second = run_workers(workers: 2, &report)
        ActiveRecord::Base.connection.add_column(:users, :email, :string)
        ActiveRecord::Base.connection.execute('DELETE FROM users')
        [first, second, run_workers(workers: 2, &report)].map { |run| run[1] }
      end

      assert_match(/_test2/, results.first.first)
      assert_equal([%w[id name], %w[id name], %w[id name email]], results.map { |result| result[1] })
      # Used as it is while nothing has changed, and new afterwards.
      assert_equal([1, 2, 1], results.map(&:last))
    end
  end

  def test_a_named_sqlite_copy_that_was_cut_short
    ours, theirs = in_project do
      template('sqlite', 'frs_cut_test')
      name_by_worker({ 'adapter' => 'sqlite3', 'database' => 'frs_cut_test.sqlite3' }, 'frs_cut_test')
      report = -> { User.count }
      run_workers(workers: 2, &report)
      File.truncate('frs_cut_test2.sqlite3', 5000)
      ours = run_workers(workers: 2, &report)
      File.binwrite('frs_cut_test2.sqlite3', File.binread('frs_cut_test.sqlite3', 5000))
      [ours, refusal { run_workers(workers: 2, &report) }]
    end

    assert_equal({ 0 => 0, 1 => 0 }, ours)
    assert_match(/frs_cut_test2.sqlite3, .* cannot be read: .*Delete it/m, theirs)
  end

  def test_a_sqlite_clone_left_by_a_killed_run_is_replaced
    results = in_project do
      template('sqlite', 'frs_left_test')
      killed_run
      left = Dir['frs_left_test.sqlite3[-_][01]'].size
      [left, run_workers(workers: 2) { [current_database, User.count] }, Dir['frs_left_test*']]
    end

    assert_equal([2, Array.new(2) { |id| [id, [clone_name('frs_left_test.sqlite3', id), 0]] }.to_h,
                  ['frs_left_test.sqlite3']], results)
  end

  def test_the_clone_of_a_killed_worker_is_deleted
    seen, left = in_project do
      template('sqlite', 'frs_killed_test')
      seen = []
      FastRspec::Runner::Hooks.on(:worker_lost, :zz_test) { seen << Dir['frs_killed_test.sqlite3?*'].size }
      work = lambda do |unit|
        User.create!
        sleep(0.1) until File.exist?('killed') || unit.zero?
        next if File.exist?('killed')

        FileUtils.touch('killed')
        Process.kill('KILL', Process.pid)
      end
      run_workers(workers: 2, units: 2, work: work)
      [seen.size, Dir['frs_killed_test.sqlite3?*']]
    end

    assert_equal([1, []], [seen, left])
  end

  # localhost and 127.0.0.1, in the database.yml of two checkouts.
  SERVERS.each do |server|
    define_method(:"test_two_runs_know_of_each_other_by_the_#{server}_server_not_by_how_it_is_spelled") do
      config = public_send(server, "frs_spelled_#{server}_test")
      skip 'the server is not on 127.0.0.1' unless config['host'] == '127.0.0.1'
      names = in_project do
        create_database(config)
        define_users
        ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
        hosts = %w[127.0.0.1 localhost]
        runs = hosts.map.with_index do |host, run|
          fork do
            sleep(0.01) until run.zero? || File.exist?('begun')
            connect(config.merge('host' => host))
            work = lambda do |_|
              FileUtils.touch(run.zero? ? 'begun' : 'both')
              sleep(0.01) until File.exist?('both')
            end
            names = run_workers(workers: 2, units: 2, work: work) { current_database }
            File.write("run#{run}", names.values.sort.inspect)
          ensure
            FileUtils.touch('both')
            exit!(0)
          end
        end
        runs.each { |pid| Process.wait(pid) }
        Array.new(2) { |run| File.read("run#{run}") }
      end
      own = ->(run) { Array.new(2) { |id| clone_name("frs_spelled_#{server}_test", id, run: run) }.inspect }

      assert_equal([own.call(nil), own.call(2)], names)
    end
  end

  # Two addresses in one database.yml: Rails takes them for two databases, and they are one.
  def test_two_addresses_of_one_database_share_its_clone
    config = postgres('frs_alias_test')
    skip 'the server is not on 127.0.0.1' unless config['host'] == '127.0.0.1'
    results = in_project do
      create_database(config)
      define_users
      other = config.merge('host' => 'localhost')
      ActiveRecord::Base.configurations = { 'test' => { 'primary' => config, 'alias' => other } }
      ActiveRecord::Base.establish_connection(:primary)
      Object.const_set(:Person, Class.new(ActiveRecord::Base) { self.table_name = 'users' })
      Person.establish_connection(:alias)
      run_workers { [User.create!.id, Person.count] }
    end

    assert_equal([[1, 1]], results.values.uniq)
  end

  # KEPT = ActiveRecord::Base.connection, or a library that memoizes one.
  ENGINES.each do |engine|
    define_method(:"test_a_kept_#{engine}_connection_leads_to_the_clone") do
      results, left = in_project do
        template(engine, "frs_kept_#{engine}_test")
        kept = ActiveRecord::Base.connection
        kept.select_value('SELECT 1')
        results = run_workers(workers: 2) do
          kept.execute("INSERT INTO users (name) VALUES ('kept')")
          User.pluck(:name)
        end
        [results, User.count]
      end

      assert_equal([{ 0 => %w[kept], 1 => %w[kept] }, 0], [results, left])
    end
  end

  def test_threads_are_told_of_a_kept_connection
    message, left = in_project do
      template('sqlite', 'frs_kept_test')
      kept = ActiveRecord::Base.connection
      kept.select_value('SELECT 1')
      work = ->(_) { kept.execute("INSERT INTO users (name) VALUES ('kept')") }
      [refusal { run_workers(workers: 2, pool: :thread, work: work) }, User.count]
    end

    assert_match(/a connection from before the workers started leads to frs_kept_test.sqlite3 itself/, message)
    assert_equal(0, left)
  end

  # A console, a database browser, a process that a test has left behind.
  SERVERS.each do |server|
    define_method(:"test_an_open_transaction_on_a_#{server}_clone_does_not_block_the_next_run") do
      config = public_send(server, "frs_open_#{server}_test")
      outcome = in_project do
        create_database(config)
        define_users
        run_workers(workers: 2) { User.create! }
        looking = fork do
          connect(config.merge('database' => clone_name(config['database'], 0)))
          ActiveRecord::Base.connection.execute('BEGIN')
          ActiveRecord::Base.connection.select_value('SELECT COUNT(*) FROM users')
          FileUtils.touch('looking')
          sleep
        end
        sleep(0.01) until File.exist?('looking')
        begin
          run_workers(workers: 2) { User.count }
        rescue StandardError => e
          e.message
        ensure
          Process.kill('KILL', looking)
          Process.wait(looking)
        end
      end

      if server == 'postgres'
        assert_equal({ 0 => 0, 1 => 0 }, outcome)
      else
        assert_match(/Another session is busy in frs_open_mysql_test.0, fast_rspec's copy .*Close it/m, outcome)
      end
    end
  end

  # What a migration changes: before, the change, and how it is seen.
  CHANGES = {
    'postgres' => [
      ['CREATE POLICY own ON users USING (id > 1)', 'ALTER POLICY own ON users USING (id > 2)',
       "SELECT qual FROM pg_policies WHERE policyname = 'own'"],
      [nil, 'ALTER TABLE users ENABLE ROW LEVEL SECURITY',
       "SELECT relrowsecurity FROM pg_class WHERE relname = 'users'"],
      ["CREATE FUNCTION who() RETURNS text LANGUAGE sql BEGIN ATOMIC SELECT 'old'; END",
       "CREATE OR REPLACE FUNCTION who() RETURNS text LANGUAGE sql BEGIN ATOMIC SELECT 'new'; END", 'SELECT who()'],
      ["CREATE FUNCTION one() RETURNS text LANGUAGE sql AS 'SELECT 1::text'", 'ALTER FUNCTION one() SECURITY DEFINER',
       "SELECT prosecdef FROM pg_proc WHERE proname = 'one'"],
      ['CREATE TYPE price AS (amount int)', 'ALTER TYPE price ADD ATTRIBUTE currency text',
       "SELECT COUNT(*) FROM pg_attribute WHERE attrelid = 'price'::regclass AND attnum > 0"],
      ['CREATE DOMAIN email AS text', "ALTER DOMAIN email SET DEFAULT 'x'",
       "SELECT typdefault FROM pg_type WHERE typname = 'email'"],
      ["CREATE FUNCTION f() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RETURN NEW; END'; " \
       'CREATE TRIGGER t BEFORE INSERT ON users FOR EACH ROW EXECUTE PROCEDURE f()',
       'ALTER TABLE users DISABLE TRIGGER t', "SELECT tgenabled FROM pg_trigger WHERE tgname = 't'"],
      [nil, "ALTER TABLE users ALTER name SET DEFAULT 'x'", 'SELECT COUNT(*) FROM pg_attrdef'],
      [nil, 'ALTER TABLE posts ALTER user_id SET NOT NULL', 'SELECT COUNT(*) FROM pg_attribute WHERE attnotnull'],
      [nil, "INSERT INTO schema_migrations VALUES ('2')", 'SELECT MAX(version) FROM schema_migrations'],
      [nil, "COMMENT ON TABLE users IS 'people'", "SELECT obj_description('users'::regclass)"],
      [nil, 'ALTER SEQUENCE users_id_seq INCREMENT BY 5', 'SELECT MAX(seqincrement) FROM pg_sequence'],
      [nil, 'GRANT CREATE ON DATABASE frs_changes_test TO pg_monitor',
       "SELECT has_database_privilege('pg_monitor', current_database(), 'CREATE')"],
      [nil, "ALTER DATABASE frs_changes_test SET application_name TO 'the, app'",
       'SELECT MAX(setconfig[1]) FROM pg_db_role_setting JOIN pg_database d ON d.oid = setdatabase ' \
       'WHERE setrole = 0 AND datname = current_database()'],
      [nil, "ALTER ROLE CURRENT_USER IN DATABASE frs_changes_test SET application_name TO 'its, app'",
       'SELECT MAX(setconfig[1]) FROM pg_db_role_setting JOIN pg_database d ON d.oid = setdatabase ' \
       'WHERE setrole <> 0 AND datname = current_database()']
    ],
    'mysql' => [
      ['CREATE FUNCTION part(part INT, whole INT) RETURNS INT DETERMINISTIC RETURN part',
       ['DROP FUNCTION part', 'CREATE FUNCTION part(whole INT, part INT) RETURNS INT DETERMINISTIC RETURN part'],
       'SELECT part(1, 2)'],
      [nil, 'CREATE EVENT tidy ON SCHEDULE EVERY 1 DAY DO DELETE FROM posts',
       'SELECT COUNT(*) FROM information_schema.events WHERE event_schema = database()'],
      ["CREATE TRIGGER a BEFORE INSERT ON users FOR EACH ROW SET NEW.name = CONCAT(NEW.name, 'a')",
       "CREATE TRIGGER b BEFORE INSERT ON users FOR EACH ROW PRECEDES a SET NEW.name = CONCAT(NEW.name, 'b')",
       'SELECT GROUP_CONCAT(trigger_name ORDER BY action_order) FROM information_schema.triggers ' \
       'WHERE trigger_schema = database()'],
      [nil, "INSERT INTO schema_migrations VALUES ('2')", 'SELECT MAX(version) FROM schema_migrations'],
      [nil, "ALTER TABLE users COMMENT = 'people'",
       "SELECT table_comment FROM information_schema.tables WHERE table_schema = database() AND table_name = 'users'"],
      [nil, 'ALTER DATABASE frs_changes_test COLLATE utf8mb4_bin', 'SELECT @@collation_database']
    ]
  }.freeze

  # A body that is no string came with PostgreSQL 14.
  def change(connection, sql)
    if connection.adapter_name == 'PostgreSQL' && connection.database_version < 140_000
      sql = sql.sub(/BEGIN ATOMIC (.*); END/, 'AS $$\\1$$')
    end
    connection.execute(sql)
  end

  CHANGES.each do |server, changes|
    define_method(:"test_#{server}_clones_follow_every_change") do
      old, template, clones = in_project do
        create_database(public_send(server, 'frs_changes_test'))
        define_users
        connection = ActiveRecord::Base.connection
        see = -> { changes.map { |_, _, look| ActiveRecord::Base.connection.select_value(look).to_s } }
        changes.filter_map(&:first).each { |sql| change(connection, sql) }
        old = run_workers(workers: 2, &see)
        changes.flat_map { |_, change, _| change }.each { |sql| change(connection, sql) }
        [old, see.call, run_workers(workers: 2, &see)]
      end

      template.zip(old[0], changes) { |now, before, change| refute_equal(before, now, change) }
      assert_equal([template], clones.values.uniq)
    end
  end

  # A clone is made anew when its signature differs, so every single change has to show there.
  def test_the_signature_of_a_postgresql_database_shows_every_change
    require 'fast_rspec/isolation/databases/postgresql'
    config = postgres('frs_changes_test')
    signatures = in_project do
      create_database(config)
      define_users
      databases = FastRspec::Isolation::Databases
      session = databases::ActiveRecordStore::Connector::Session.new(ActiveRecord::Base.connection)
      CHANGES['postgres'].flat_map do |before, change, _|
        [before, change].compact.map do |sql|
          change(ActiveRecord::Base.connection, sql)
          signature = databases::PostgresqlSignature
          signature.of(session, signature.query(session, ['schema_migrations']))
        end
      end
    end

    assert_equal(signatures.uniq, signatures)
  end

  # Nothing of this is a change: temporary tables, a refresh that is rolled back, statistics.
  def test_postgresql_clones_survive_what_tests_do_every_day
    config = postgres('frs_daily_test')
    first, second = in_project do
      create_database(config)
      define_users
      ActiveRecord::Base.connection.execute('CREATE MATERIALIZED VIEW names AS SELECT name FROM users')
      Array.new(2) do
        run_workers(workers: 2) do
          statements = ['CREATE TEMPORARY TABLE scratch (id int, long text)',
                        "INSERT INTO users (name) VALUES ('ann')", 'BEGIN', 'REFRESH MATERIALIZED VIEW names',
                        'ROLLBACK', 'ANALYZE', 'VACUUM names',
                        'VACUUM FULL users']
          statements.each { |sql| User.connection.execute(sql) }
          User.connection.select_value('SELECT oid FROM pg_database WHERE datname = current_database()')
        end
      end
    end

    assert_equal(first, second)
  end

  # Reference data, or another application's: maybe big, and maybe in use.
  def test_a_database_that_is_not_in_the_test_environment_is_shared
    config = postgres('frs_app_test')
    results = nil
    _out, err = capture_subprocess_io do
      results = in_project do
        create_database(config)
        define_users
        with_other_database(config, 'frs_reference') { |connection| create_orders(connection) }
        Other.establish_connection(config.merge('database' => 'frs_reference'))
        run_workers(workers: 2) { [Other.connection.select_value('SELECT current_database()'), current_database] }
      end
    end

    assert_equal(Array.new(2) { |id| [id, ['frs_reference', clone_name('frs_app_test', id)]] }.to_h, results)
    assert_match(/workers share frs_reference, which a model connects to/, err)
  end

  # Its name in database.yml is that of another database's configuration, as Rails calls both `primary`.
  def test_a_test_database_connected_to_by_hand_does_not_get_the_name_of_the_primary
    results = in_project do
      template('sqlite', 'frs_main_test')
      name_by_worker({ 'adapter' => 'sqlite3', 'database' => 'frs_main_test.sqlite3' }, 'frs_main_test')
      Object.const_set(:Other, Class.new(ActiveRecord::Base) { def self.name = 'Other' })
      Other.establish_connection('adapter' => 'sqlite3', 'database' => 'frs_other_test.sqlite3')
      run_workers(workers: 2) { [current_database, Other.connection_db_config.database] }
    end

    assert_equal({ 0 => ['frs_main_test.sqlite3', clone_name('frs_other_test.sqlite3', 0)],
                   1 => ['frs_main_test2.sqlite3', clone_name('frs_other_test.sqlite3', 1)] }, results)
  end

  # Loaded with the suite it would have a clone.
  def test_a_model_that_a_test_loads_and_that_connects_by_hand_is_mentioned
    config, other = %w[frs_eager_test frs_lazy_test].map { |name| postgres(name) }
    _out, err = capture_subprocess_io do
      in_project do
        create_database(other)
        create_orders(ActiveRecord::Base.connection)
        create_database(config)
        define_users
        File.write('order.rb', "Order = Class.new(ActiveRecord::Base)\nOrder.establish_connection(#{other.inspect})\n")
        Object.autoload(:Order, "#{Dir.pwd}/order.rb")
        FastRspec::Runner.say('the run begins')
        run_workers(workers: 2, units: 2, work: ->(_) { [User.count, Order.count, sleep(0.2)] })
      end
    end

    assert_equal(1, err.lines.grep(/workers share/).size)
    assert_match(/the run begins\n.*workers share frs_lazy_test, .*Name it in the test environment/m, err)
  end

  %w[postgres mysql].each do |engine|
    define_method(:"test_a_#{engine}_database_that_a_test_makes_is_not_mentioned") do
      _out, err = capture_subprocess_io do
        in_project do
          template(engine, "frs_maker_#{engine}_test")
          settings = ActiveRecord::Base.connection_db_config.configuration_hash
          Object.const_set(:Other, Class.new(ActiveRecord::Base) { def self.name = 'Other' })
          make = lambda do |unit|
            name = "frs_made_#{engine}_#{unit}"
            User.connection.execute("CREATE DATABASE #{name}")
            Other.establish_connection(settings.merge(database: name))
            Other.connection.select_value('SELECT 1')
            Other.remove_connection
            User.connection.execute("DROP DATABASE #{name}")
          end
          run_workers(workers: 2, units: 2, work: make)
        end
      end

      refute_match(/workers share/, err)
    end
  end

  # On a server where no worker has a copy, so that nothing tells what had been there. A name of their own for each.
  def test_a_database_that_a_test_makes_on_another_server_is_not_mentioned
    there = mysql(nil)
    _out, err = capture_subprocess_io do
      in_project do
        template('postgres', 'frs_makes_elsewhere_test')
        Object.const_set(:Other, Class.new(ActiveRecord::Base) { def self.name = 'Other' })
        make = lambda do |unit|
          Other.establish_connection(there)
          Other.connection.recreate_database(name = "frs_made_elsewhere_#{unit}")
          2.times do
            Other.establish_connection(there.merge('database' => name))
            Other.connection.select_value('SELECT 1')
          end
          Other.connection.drop_database(name)
        end
        run_workers(workers: 2, units: 2, work: ->(unit) { all_have_begun(2) && make.call(unit) })
      end
    end

    refute_match(/workers share/, err)
  end

  # Of libpq: neither database.yml nor a URL says it.
  def test_a_database_that_is_named_by_pgdatabase
    config = postgres('frs_nameless_test')
    results = in_project do
      create_database(config)
      define_users
      ENV['PGDATABASE'] = config['database']
      connect(config.except('database'))
      run_workers(workers: 2, units: 2, work: ->(_) { User.create! if all_have_begun(2) }) do
        [User.connection.current_database, User.count, ENV.fetch('PGDATABASE')]
      end
    end
    clones = Array.new(2) { |id| clone_name('frs_nameless_test', id) }

    assert_equal(clones.each_with_index.to_h { |name, id| [id, [name, 1, name]] }, results)
  end

  # Active Job's async adapter, `load_async` and futures use threads that belong to nobody.
  # rubocop:disable-next Metrics/AbcSize
  def test_a_job_on_a_shared_thread_has_the_databases_of_the_worker_that_gave_it
    seen, late = in_project do
      template('sqlite', 'frs_jobs_test')
      require 'concurrent'
      options = { executor: Concurrent::FixedThreadPool.new(1) }
      where = -> { File.basename(ActiveRecord::Base.connection_pool.db_config.database) }
      seen = Queue.new
      work = lambda do |_|
        all_have_begun(2)
        jobs = [Concurrent::Future.execute(options, &where),
                Concurrent::ScheduledTask.execute(0.05, options, &where)]
        seen << [where.call, *jobs.map(&:value)]
      end
      run_workers(pool: :thread, workers: 2, units: 4, work: work)
      [Array.new(seen.size) { seen.pop }, Concurrent::Future.execute(options, &where).value]
    end

    assert_equal(Array.new(2) { |id| [clone_name('frs_jobs_test.sqlite3', id)] * 3 }, seen.uniq.sort)
    assert_equal('frs_jobs_test.sqlite3', late)
  end

  # The one that takes its place has its number, but nothing to do with what the dead one had.
  def test_a_thread_that_dies_is_replaced_by_one_with_a_database
    template_rows, counts = in_project do
      template('sqlite', 'frs_dying_test')
      work = lambda do |_|
        User.create!
        sleep 0.02
        FileUtils.touch('died') && Thread.current.kill unless File.exist?('died')
      end
      counts = run_workers(pool: :thread, workers: 2, units: 12, work: work) { User.count }
      [User.count, counts]
    end

    assert_equal([0, 1], counts.keys.sort)
    assert_equal([0, true], [template_rows, counts.values.all?(&:positive?)])
  end

  # Its connection would be the app's own, to the database that the clones are made of.
  # rubocop:disable-next Metrics/AbcSize
  def test_a_thread_that_outlives_its_worker_reaches_neither_the_template_nor_the_next_worker
    messages, counts = in_project do
      template('sqlite', 'frs_late_test')
      threads = Queue.new
      work = lambda do |_|
        threads << Thread.new do
          %w[over again].map do |moment|
            sleep(0.01) until File.exist?(moment)
            refusal { User.create! }.tap { FileUtils.touch("#{moment}#{Thread.current.object_id}") }
          end
        end
      end
      run_workers(pool: :thread, workers: 2, units: 2, work: work)
      FileUtils.touch('over')
      sleep(0.01) until Dir['over?*'].size == 2
      meanwhile = lambda do |_|
        FileUtils.touch('again')
        sleep(0.01) until Dir['again?*'].size == 2
      end
      counts = run_workers(pool: :thread, workers: 2, units: 2, work: meanwhile) { User.count }
      [Array.new(threads.size) { threads.pop.value }, [User.count, *counts.values]]
    end

    assert_equal([2, 2], messages.map(&:size))
    assert_equal([0], counts.uniq)
    messages.flatten.each { |message| assert_match(/worker \d has finished, .* still uses Active Record/, message) }
  end
end
