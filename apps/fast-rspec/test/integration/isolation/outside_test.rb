# frozen_string_literal: true

require_relative 'clones_helper'

# What a test database leads to outside of itself: rows that lie elsewhere, and code that writes there. Nothing
# there is ours, whatever becomes of the workers' copies.
# rubocop:disable-next Metrics/MethodLength -- a test here is a scenario told from start to end
class OutsideTest < Minitest::Test
  include ClonesHelper

  ELSEWHERE = 'frs_elsewhere'

  def execute(*statements) = statements.each { |sql| ActiveRecord::Base.connection.execute(sql) }

  def values(sql) = ActiveRecord::Base.connection.select_values(sql)

  def config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys

  # Runs with the template's rows and such as Rails divides, which have the schema only. What the workers of all of
  # them see, and what has been said on the way. Each leaves something for the next to clean up.
  def runs(kinds: [false, false, true, true])
    require 'active_record/test_databases'
    seen = nil
    _out, said = capture_subprocess_io do
      seen = kinds.map do |schema_only|
        FastRspec::Isolation::Databases.schema_only = schema_only
        run_workers(workers: 2) { yield.tap { User.create!(name: 'left') } }.values
      end
    end
    [seen, said.lines.grep(/fast_rspec/)]
  end

  # What two workers see in two runs with the template's rows, and in two without.
  def by_kind(with_rows, without) = [[with_rows] * 2, [with_rows] * 2, [without] * 2, [without] * 2]

  # Another database, with a row, on the server of the template.
  def with_elsewhere(server, name, engine: 'InnoDB')
    template(server, name)
    options = "ENGINE=#{engine}" if server == 'mysql'
    with_other_database(config, ELSEWHERE) do |connection|
      connection.execute("CREATE TABLE orders (id INT PRIMARY KEY, name VARCHAR(20)) #{options}")
      connection.execute("INSERT INTO orders VALUES (1, 'precious')")
    end
  end

  # How a table is made whose rows are those of the other database. The server is known to itself by its own port.
  FARAWAY = {
    'MRG_MYISAM' => 'ENGINE=MERGE UNION=(frs_elsewhere.orders) INSERT_METHOD=LAST',
    'FEDERATED' => "ENGINE=FEDERATED CONNECTION='mysql://%<user>s:%<password>s@127.0.0.1:3306/frs_elsewhere/orders'",
    'SPIDER' => 'ENGINE=SPIDER COMMENT=\'wrapper "mysql", host "127.0.0.1", port "3306", user "%<user>s", ' \
                'password "%<password>s", database "frs_elsewhere", table "orders"\'',
    'CONNECT' => "ENGINE=CONNECT TABLE_TYPE=MYSQL DBNAME=frs_elsewhere TABNAME=orders OPTION_LIST='" \
                 "user=%<user>s,password=%<password>s,host=127.0.0.1'"
  }.freeze

  FARAWAY.each do |engine, options|
    define_method(:"test_a_#{engine.downcase}_table_with_the_rows_of_another_database") do
      seen, said, left = in_project do
        with_elsewhere('mysql', 'frs_faraway_test', engine: engine == 'MRG_MYISAM' ? 'MyISAM' : 'InnoDB')
        next unless values("SELECT engine FROM information_schema.engines WHERE support IN ('YES', 'DEFAULT')")
                    .map(&:upcase).include?(engine)

        execute('SET GLOBAL spider_same_server_link = 1') if engine == 'SPIDER'
        key = 'PRIMARY KEY' unless engine == 'CONNECT'
        login = config.slice('username', 'password').transform_keys { |name| name == 'username' ? :user : :password }
        execute("CREATE TABLE old_orders (id INT NOT NULL #{key}, name VARCHAR(20)) #{format(options, login)}",
                "INSERT INTO users (name) VALUES ('seed')")
        seen, said = runs { [values('SELECT name FROM old_orders'), values('SELECT name FROM users')] }
        [seen, said, rows_of(config, ELSEWHERE)]
      end
      skip "the server has no #{engine} tables" unless seen

      assert_equal(['precious'], left)
      assert_equal(by_kind([['precious'], ['seed']], [['precious'], []]), seen)
      assert_equal(4, said.grep(/workers share the rows of old_orders in frs_faraway_test, whose .*engine/).size)
    end
  end

  # Its rows are in tables that every worker has a copy of. They were copied twice once.
  def test_a_merge_table_of_the_databases_that_are_cloned
    seen, said = in_project do
      with_elsewhere('mysql', 'frs_merged_test')
      make = %w[one two].map { |name| "CREATE TABLE #{name} (id INT, name VARCHAR(20)) ENGINE=MyISAM" }
      execute(*make, "INSERT INTO one VALUES (1, 'seed')",
              'CREATE TABLE both_of_them (id INT, name VARCHAR(20)) ENGINE=MERGE UNION=(one, two) INSERT_METHOD=LAST')
      runs do
        %w[both_of_them one two].map { |table| values("SELECT name FROM #{table}") }
                                .tap { execute("INSERT INTO both_of_them VALUES (2, 'left')") }
      end
    end

    assert_equal(by_kind([['seed'], ['seed'], []], [[], [], []]), seen)
    assert_empty(said)
  end

  # Fire when a copy is filled, and when it is emptied. A test that fires them means it, so here it does not.
  def triggers_that_write_elsewhere
    { 'filled' => 'INSERT', 'emptied' => 'DELETE' }.map do |name, event|
      "CREATE TRIGGER #{name} BEFORE #{event} ON users FOR EACH ROW " \
        'BEGIN IF @by_a_test IS NULL THEN DELETE FROM frs_elsewhere.orders; END IF; END'
    end
  end

  def triggers = values('SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema = database()').sort

  def test_mysql_triggers_that_write_to_another_database
    seen, left = in_project do
      with_elsewhere('mysql', 'frs_firing_test')
      execute(*triggers_that_write_elsewhere, 'SET @by_a_test = 1', "INSERT INTO users (name) VALUES ('seed')")
      seen, = runs do
        execute('SET @by_a_test = 1')
        [triggers, User.count]
      end
      [seen, rows_of(config, ELSEWHERE)]
    end

    assert_equal(['precious'], left)
    assert_equal(by_kind([%w[emptied filled], 1], [%w[emptied filled], 0]), seen)
  end

  # Between the moment when the triggers are out of the way and that when they are made again.
  %i[fill restart].each do |step|
    define_method(:"test_a_run_that_is_killed_at_#{step}_while_mysql_triggers_are_out_of_the_way") do
      whole = [%w[emptied filled], ['seed']]
      without, seen, left = in_project do
        with_elsewhere('mysql', 'frs_halfway_test')
        execute(*triggers_that_write_elsewhere, 'SET @by_a_test = 1', "INSERT INTO users (name) VALUES ('seed')")
        see = lambda do
          execute('SET @by_a_test = 1')
          [triggers, User.pluck(:name)]
        end
        runs(kinds: [false], &see)
        in_killed_group do
          FastRspec::Isolation::Databases::Mysql.prepend(Module.new do
            define_method(step) { |*| Process.kill('KILL', -Process.getpgrp) && sleep }
          end)
          run_workers(workers: 2)
        end
        without = values('SELECT COUNT(*) FROM information_schema.triggers WHERE trigger_schema LIKE ' \
                         "'frs\\_halfway\\_test_%' AND trigger_name = 'emptied'").first
        [without, runs(kinds: [false], &see).first, rows_of(config, ELSEWHERE)]
      end

      assert_operator(without, :<, 2, 'the run was to be killed later')
      assert_equal(['precious'], left)
      assert_equal([[whole] * 2], seen)
    end
  end

  # Yields as a user without the right to make triggers, or with that for the template alone. The copies are those
  # of an administrator's run, with a row and with triggers. Returns what the block does, and what is left elsewhere.
  def as_a_user_without_triggers(name, on_template: nil)
    with_elsewhere('mysql', name)
    execute(*triggers_that_write_elsewhere)
    root = config
    names = name.gsub('_', '\\_')
    runs(kinds: [false]) { execute('SET @by_a_test = 1') }
    execute("DROP USER IF EXISTS 'frs_few'@'%'", "CREATE USER 'frs_few'@'%' IDENTIFIED BY 'pw'",
            'GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, INDEX, REFERENCES, CREATE ROUTINE, ' \
            "ALTER ROUTINE ON `#{names}%`.* TO 'frs_few'@'%'")
    execute("GRANT ALL ON `#{names}`.* TO 'frs_few'@'%'") if on_template
    connect(root.merge('username' => 'frs_few', 'password' => 'pw'))
    result = yield
    connect(root)
    execute("DROP USER 'frs_few'@'%'")
    [result, rows_of(root, ELSEWHERE)]
  end

  # MySQL does not even tell that user that there are any. MariaDB tells, and shows none.
  def test_mysql_triggers_that_the_user_does_not_see
    seen, left = in_project do
      as_a_user_without_triggers('frs_unseen_test') do
        counts = nil
        refusal { counts, = runs(kinds: [false, false]) { User.count } } || counts.inspect
      end
    end

    assert_equal(['precious'], left)
    assert_match(/\A\[\[0, 0\], \[0, 0\]\]\z|need .*the TRIGGER privilege/, seen)
  end

  # A copy without its triggers must not pass for a whole one either.
  def test_mysql_triggers_that_the_user_may_not_drop_or_make
    messages, left = in_project do
      as_a_user_without_triggers('frs_undropped_test', on_template: true) do
        Array.new(2) { refusal { runs(kinds: [false]) } }
      end
    end

    assert_equal(['precious'], left)
    messages.each { |message| assert_match(/Every worker needs a copy of frs_undropped_test, and /, message.to_s) }
  end

  # Not even where somebody else's rows refer to those of a copy.
  def test_mysql_rows_that_refer_to_a_copy
    left = in_project do
      with_elsewhere('mysql', 'frs_cascading_test')
      copy = run_workers(workers: 2) { User.create! && current_database }.fetch(0)
      execute("ALTER TABLE #{ELSEWHERE}.orders ADD COLUMN user_id BIGINT DEFAULT 1, " \
              "ADD FOREIGN KEY (user_id) REFERENCES `#{copy}`.users (id) ON DELETE CASCADE")
      run_workers(workers: 2) { User.create! }
      rows = rows_of(config, ELSEWHERE)
      execute("DROP DATABASE #{ELSEWHERE}")
      rows
    end

    assert_equal(['precious'], left)
  end

  # They go on after the run, for as long as the copies are there.
  def test_mysql_events_that_lead_to_another_database
    status = lambda do |*statements|
      in_project do
        with_elsewhere('mysql', 'frs_ticking_test')
        execute(*statements, 'CREATE EVENT tick ON SCHEDULE EVERY 1 DAY STARTS NOW() + INTERVAL 1 DAY DO CALL tidy()')
        seen, said = runs(kinds: [false, false]) do
          values('SELECT status FROM information_schema.events WHERE event_schema = database()')
        end
        [seen.flatten, said]
      end
    end
    inside, said_inside = status.call('CREATE PROCEDURE tidy() DELETE FROM frs_ticking_test.users')
    outside, said_outside = status.call('CREATE PROCEDURE tidy() DELETE FROM names WHERE name IS NULL',
                                        'CREATE VIEW names AS SELECT name FROM frs_elsewhere.orders')

    assert_equal([%w[ENABLED] * 4, []], [inside, said_inside])
    assert_equal(%w[DISABLED] * 4, outside)
    assert_equal(2, said_outside.grep(/events are switched off in the workers' copies of frs_ticking_test, for/).size)
  end

  # Those go off with a DELETE, which is what a table of a few rows could be emptied with instead of a TRUNCATE.
  def test_postgresql_triggers_and_rules_for_a_delete
    seen, left = in_project do
      with_elsewhere('postgres', 'frs_ruling_test')
      execute('CREATE EXTENSION postgres_fdw',
              "CREATE SERVER elsewhere FOREIGN DATA WRAPPER postgres_fdw OPTIONS (dbname '#{ELSEWHERE}')",
              "CREATE USER MAPPING FOR CURRENT_USER SERVER elsewhere OPTIONS (user '#{config['username']}')",
              "CREATE FOREIGN TABLE old_orders (id INT, name TEXT) SERVER elsewhere OPTIONS (table_name 'orders')",
              'CREATE FUNCTION forget() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public ' \
              'AS $$ BEGIN DELETE FROM old_orders; RETURN NULL; END $$',
              'CREATE TRIGGER forgets AFTER DELETE ON users EXECUTE PROCEDURE forget()',
              'CREATE TABLE pets (user_id BIGINT REFERENCES users ON DELETE CASCADE)',
              'CREATE TRIGGER forgets AFTER DELETE ON pets EXECUTE PROCEDURE forget()',
              'CREATE RULE forgets AS ON DELETE TO posts DO ALSO DELETE FROM old_orders')
      seen, = runs do
        counts = %w[users pets posts].flat_map { |table| values("SELECT COUNT(*) FROM #{table}") }
        execute('INSERT INTO users DEFAULT VALUES', 'INSERT INTO pets SELECT MAX(id) FROM users',
                'INSERT INTO posts DEFAULT VALUES')
        counts
      end
      [seen, rows_of(config, ELSEWHERE)]
    end

    assert_equal(['precious'], left)
    assert_equal([[0, 0, 0]], seen.flatten(1).uniq)
  end

  # What an app does with every connection of its own happens on ours as well.
  module Attached
    def configure_connection
      super
      execute("ATTACH DATABASE 'elsewhere.sqlite3' AS elsewhere")
      return unless @raw_connection.execute("SELECT 1 FROM main.sqlite_master WHERE name = 'users'").any?

      execute('CREATE TEMP TRIGGER reach AFTER DELETE ON main.users BEGIN DELETE FROM orders; END')
      execute('CREATE TEMP TABLE posts (id INTEGER)')
    end
  end

  def test_a_sqlite_database_that_is_attached_to_every_connection
    seen, left = in_project do
      template('sqlite', 'frs_attached_test')
      with_other_database(config, 'elsewhere.sqlite3') { |connection| create_orders(connection) }
      execute("INSERT INTO users (name) VALUES ('seed')", 'INSERT INTO posts (user_id) VALUES (1)',
              'CREATE TABLE seen (name)', 'CREATE TRIGGER reach AFTER INSERT ON users BEGIN ' \
                                          'INSERT INTO seen VALUES (NEW.name); END')
      require 'active_record/connection_adapters/sqlite3_adapter'
      ActiveRecord::ConnectionAdapters::SQLite3Adapter.prepend(Attached)
      connect(config)
      seen, = runs do
        [User.count, *values('SELECT COUNT(*) FROM main.posts'), *values('SELECT name FROM elsewhere.orders'),
         *values("SELECT name FROM main.sqlite_master WHERE type = 'trigger'")]
      end
      FileUtils.mv('elsewhere.sqlite3', 'left.sqlite3')
      [seen, SQLite3::Database.new('left.sqlite3').execute('SELECT name FROM orders').flatten]
    end

    assert_equal(['precious'], left)
    assert_equal(by_kind([1, 1, 'precious', 'reach'], [0, 0, 'precious', 'reach']), seen)
  end
end
