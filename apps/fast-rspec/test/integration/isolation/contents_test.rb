# frozen_string_literal: true

require_relative 'clones_helper'

# What a clone has from the template, and what it must not have.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class ContentsTest < Minitest::Test
  include ClonesHelper

  def execute(*statements) = statements.each { |sql| ActiveRecord::Base.connection.execute(sql) }

  # What the workers of three runs return: the first makes the clones, the others find them on a server.
  def three_runs(&report) = Array.new(3) { run_workers(workers: 2, &report).values }

  def assert_everywhere(expected, runs) = assert_equal([[expected] * 2] * 3, runs)

  # Workers of Rails' own would get the schema and no rows.
  def as_divided_by_rails
    require 'active_record/test_databases'
    FastRspec::Isolation::Databases.schema_only = true
  end

  # The next user is the 100th. Then there is a post, and the next one is the 50th.
  AHEAD = {
    'postgres' => ["SELECT setval('users_id_seq', 99)",
                   'INSERT INTO posts DEFAULT VALUES', "SELECT setval('posts_id_seq', 49)"],
    'mysql' => ['ALTER TABLE users AUTO_INCREMENT = 100',
                'INSERT INTO posts VALUES ()', 'ALTER TABLE posts AUTO_INCREMENT = 50'],
    'sqlite' => ["INSERT INTO sqlite_sequence VALUES ('users', 99)",
                 'INSERT INTO posts DEFAULT VALUES', "UPDATE sqlite_sequence SET seq = 49 WHERE name = 'posts'"]
  }.freeze

  ENGINES.each do |engine|
    define_method(:"test_ids_go_on_in_a_#{engine}_clone_where_the_template_does") do
      empty, with_a_post, serial = in_project do
        template(engine, "frs_ids_#{engine}_test")
        users, *posts = AHEAD.fetch(engine)
        ids = -> { [User.create!.id, Post.create!.id] }
        execute(users)
        empty = three_runs(&ids)
        execute(*posts)
        [empty, three_runs(&ids), ids.call]
      end

      assert_everywhere([100, 1], empty)
      assert_everywhere([100, 50], with_a_post)
      assert_equal([100, 50], serial)
    end

    define_method(:"test_ids_start_over_in_a_#{engine}_clone_without_rows") do
      runs = in_project do
        template(engine, "frs_anew_#{engine}_test")
        execute(*AHEAD.fetch(engine))
        as_divided_by_rails
        three_runs { [User.create!.id, Post.create!.id] }
      end

      assert_everywhere([1, 1], runs)
    end
  end

  def test_a_mysql_counter_that_a_migration_has_moved_since
    ids = in_project do
      template('mysql', 'frs_moved_test')
      run_workers(workers: 2)
      execute('ALTER TABLE users AUTO_INCREMENT = 1000')
      three_runs { User.create!.id }
    end

    assert_everywhere(1000, ids)
  end

  # As in three serial runs on the test database itself. To give them back would take a write to disk for every
  # table that a test has used.
  def test_mysql_ids_of_transactions_that_were_rolled_back_stay_used_up
    clones, serial = in_project do
      template('mysql', 'frs_rolled_back_test')
      execute('ALTER TABLE users AUTO_INCREMENT = 100')
      use = lambda do
        id = nil
        User.transaction { (id = User.create!.id) && raise(ActiveRecord::Rollback) }
        [id, User.count]
      end
      [three_runs(&use), Array.new(3) { [ActiveRecord::Base.connection.reconnect!, use.call].last }]
    end

    assert_equal([[100, 0], [101, 0], [102, 0]], serial)
    assert_equal(serial.map { |run| [run] * 2 }, clones)
  end

  # TRUNCATE does nothing for these: a table that no row got into, one with partitions, and a sequence of
  # no table.
  def test_postgresql_sequences_that_are_not_restarted_with_a_table
    with_rows, without_rows, serial = in_project do
      template('postgres', 'frs_sequences_test')
      execute('ALTER SEQUENCE users_id_seq RESTART WITH 1000')
      execute('CREATE TABLE "Strict" (id serial, name text NOT NULL)',
              'CREATE TABLE parts (id bigserial, kind int) PARTITION BY LIST (kind)',
              'CREATE TABLE parts_1 PARTITION OF parts FOR VALUES IN (1)', "SELECT setval('parts_id_seq', 19)",
              'CREATE SCHEMA "tenant.test"', 'CREATE SEQUENCE "tenant.test".numbers START 7')
      ids = lambda do
        refusal { execute('INSERT INTO "Strict" (name) VALUES (NULL)') }
        [%q(SELECT nextval('"Strict_id_seq"')), 'INSERT INTO parts (kind) VALUES (1) RETURNING id',
         %q(SELECT nextval('"tenant.test".numbers')), 'INSERT INTO users DEFAULT VALUES RETURNING id']
          .map { |sql| User.connection.select_value(sql) }
      end
      with_rows = three_runs(&ids)
      as_divided_by_rails
      [with_rows, three_runs(&ids), ids.call]
    end

    assert_everywhere([2, 20, 7, 1000], with_rows)
    assert_everywhere([2, 1, 7, 1], without_rows)
    assert_equal([2, 20, 7, 1000], serial)
  end

  def test_postgresql_sequences_that_have_given_no_number
    moved, without_rows = in_project do
      template('postgres', 'frs_unused_test')
      execute('ALTER SEQUENCE users_id_seq RESTART WITH 1000')
      run_workers(workers: 2)
      execute('ALTER SEQUENCE users_id_seq RESTART WITH 1')
      moved = three_runs { User.create!.id }
      as_divided_by_rails
      [moved, three_runs { User.create!.id.tap { execute("SELECT setval('users_id_seq', 50, false)") } }]
    end

    assert_everywhere(1, moved)
    assert_everywhere(1, without_rows)
  end

  # Not a table's rows, so no TRUNCATE gets rid of them. The view has rows that no table has, so it is
  # refreshed in a clone without the template's as well.
  { 'a_refreshed_view' => ['REFRESH MATERIALIZED VIEW names', 'SELECT COUNT(*) FROM names'],
    'a_view_refreshed_concurrently' => ['REFRESH MATERIALIZED VIEW CONCURRENTLY names', 'SELECT COUNT(*) FROM names'],
    'a_large_object' => ['SELECT lo_create(0)', 'SELECT COUNT(*) + 1 FROM pg_largeobject_metadata'] }
    .each do |what, (leave, count)|
    define_method(:"test_a_postgresql_clone_keeps_nothing_of_#{what}") do
      found = lambda do
        User.connection.select_value(count).tap do
          User.create!(name: 'left')
          execute(leave)
        end
      end
      with_rows, without_rows = in_project do
        template('postgres', 'frs_outside_test')
        execute("CREATE MATERIALIZED VIEW names AS SELECT 'always' AS name UNION SELECT name FROM users",
                'CREATE UNIQUE INDEX ON names (name)')
        with_rows = three_runs(&found)
        User.create!(name: 'template')
        execute('REFRESH MATERIALIZED VIEW names')
        as_divided_by_rails
        [with_rows, three_runs(&found)]
      end

      assert_everywhere(1, with_rows)
      assert_everywhere(1, without_rows)
    end
  end

  # One that has the name of our mark, which is a procedure, and one text that is another's but for what we leave
  # out when we compare tables.
  def test_mysql_objects_that_look_like_ours
    before, after = in_project do
      template('mysql', 'frs_alike_test')
      execute('CREATE FUNCTION fast_rspec_copy() RETURNS INT DETERMINISTIC RETURN 7',
              "CREATE TABLE texts (body varchar(99) DEFAULT 'a CHARACTER SET b COLLATE c')",
              'CREATE FUNCTION said() RETURNS TEXT DETERMINISTIC RETURN "a CHARACTER SET b COLLATE c"')
      found = lambda do
        execute('INSERT INTO texts VALUES ()')
        ['SELECT fast_rspec_copy()', 'SELECT body FROM texts', 'SELECT said()']
          .map { |sql| User.connection.select_value(sql) }
      end
      before = three_runs(&found)
      execute("ALTER TABLE texts ALTER body SET DEFAULT 'a COLLATE c'", 'DROP FUNCTION said',
              'CREATE FUNCTION said() RETURNS TEXT DETERMINISTIC RETURN "a COLLATE c"')
      [before, three_runs(&found)]
    end

    assert_everywhere([7, *['a CHARACTER SET b COLLATE c'] * 2], before)
    assert_everywhere([7, *['a COLLATE c'] * 2], after)
  end

  def test_a_mariadb_sequence_goes_on_after_the_rows_that_were_copied
    counts = in_project do
      template('mysql', 'frs_numbers_test')
      next unless ActiveRecord::Base.connection.mariadb?

      execute('CREATE SEQUENCE numbers',
              'CREATE TABLE bills (id BIGINT DEFAULT NEXTVAL(numbers) PRIMARY KEY, name TEXT)',
              "INSERT INTO bills (name) VALUES ('reference')")
      three_runs do
        execute("INSERT INTO bills (name) VALUES ('new')")
        User.connection.select_value('SELECT COUNT(*) FROM bills')
      end
    end
    skip 'MySQL has no sequences' unless counts

    assert_everywhere(2, counts)
  end

  # `ALTER DATABASE ... SET search_path` says where the tables of the schema file go, and where they are found.
  def test_a_postgresql_clone_from_the_schema_file_has_the_settings_and_grants_of_the_template
    config = postgres('frs_settings_test')
    of_database = <<~SQL
      SELECT current_setting('search_path'), (SELECT string_agg(item::text, ' ' ORDER BY item::text) FROM unnest(datacl) item),
             (SELECT schemaname FROM pg_tables WHERE tablename = 'users')
      FROM pg_database WHERE datname = current_database()
    SQL
    runs, expected = in_project do
      create_database(config)
      execute("ALTER DATABASE #{config['database']} SET search_path TO app, public",
              "GRANT CREATE ON DATABASE #{config['database']} TO pg_signal_backend")
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      FileUtils.mkdir_p('db')
      File.write('db/schema.rb', <<~RUBY)
        ActiveRecord::Schema.define(version: 1) do
          create_schema 'app'
          create_table(:users) { |t| t.string :name }
        end
      RUBY
      ActiveRecord::Tasks::DatabaseTasks.db_dir = 'db'
      load './db/schema.rb'
      Object.const_set(:User, Class.new(ActiveRecord::Base))
      expected = ActiveRecord::Base.connection.select_rows(of_database)
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      other = PG.connect(host: config['host'], port: config['port'], user: config['username'],
                         password: config['password'], dbname: config['database'])
      runs = three_runs { [User.create!.id, *User.connection.select_rows(of_database)] }
      other.close
      [runs, expected]
    end

    assert_equal('app', expected.first.last)
    assert_everywhere([1, *expected], runs)
  end

  # How each is made, and how a row gets in. The gem's own SQLite knows FTS5 only.
  VIRTUAL = {
    'pages' => ['fts5(body)', "INSERT INTO pages VALUES ('left')"],
    'words' => ["fts5(body, content='')", "INSERT INTO words (rowid, body) VALUES (1, 'left')"],
    'names' => ["fts5(name, content='users', content_rowid='id')"], # which a trigger keeps up to date
    'old_pages' => ['fts4(body)', "INSERT INTO old_pages VALUES ('left')"],
    'old_words' => ['fts4(body, content="")', "INSERT INTO old_words (docid, body) VALUES (1, 'left')"],
    'places' => ['rtree(id, low, high)', 'INSERT INTO places VALUES (1, 0, 1)']
  }.freeze

  TRIGGERS = [<<~ADDED, <<~GONE].freeze
    CREATE TRIGGER added AFTER INSERT ON users BEGIN
      INSERT INTO names (rowid, name) VALUES (new.id, new.name);
    END
  ADDED
    CREATE TRIGGER gone AFTER DELETE ON users BEGIN
      INSERT INTO names (names, rowid, name) VALUES ('delete', old.id, old.name);
      INSERT INTO deleted VALUES (old.name);
    END
  GONE

  def test_a_sqlite_clone_without_rows_has_none_in_virtual_tables_and_logs
    results = in_project do
      template('sqlite', 'frs_virtual_test')
      modules = ActiveRecord::Base.connection.select_values('SELECT name FROM pragma_module_list')
      tables = VIRTUAL.select { |_table, (how, _row)| modules.include?(how[/\w+/]) }
      tables.each { |table, (how, row)| execute("CREATE VIRTUAL TABLE #{table} USING #{how}", *row) }
      execute('CREATE TABLE deleted (name TEXT)', *TRIGGERS)
      User.create!(name: 'left')
      as_divided_by_rails
      count = lambda do |table, word|
        condition = " WHERE #{table} MATCH '#{word}'" unless table == 'places'
        User.connection.select_value("SELECT COUNT(*) FROM #{table}#{condition}")
      end
      run_workers(workers: 2) do
        left = [User.count, *tables.keys.map { |table| count.call(table, 'left') }]
        user = User.create!(name: 'new')
        found = count.call('names', 'new')
        user.destroy
        [left.sum, found, count.call('names', 'new'), User.connection.select_values('SELECT name FROM deleted')]
      end
    end

    assert_equal([[0, 1, 0, ['new']]], results.values.uniq)
  end

  # Of an extension that only the app loads. The table would be of no use to it without what is in there.
  def test_a_sqlite_virtual_table_whose_module_is_not_there_stays_whole
    results = in_project do
      template('sqlite', 'frs_module_test')
      execute('CREATE TABLE near_info (version INTEGER)', 'INSERT INTO near_info VALUES (4)',
              'PRAGMA writable_schema = ON',
              'INSERT INTO sqlite_master (type, name, tbl_name, rootpage, sql) ' \
              "VALUES ('table', 'near', 'near', 0, 'CREATE VIRTUAL TABLE near USING absent(x)')")
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      User.create!
      as_divided_by_rails
      run_workers(workers: 2) { [User.count, User.connection.select_values('SELECT version FROM near_info')] }
    end

    assert_equal([[0, [4]]], results.values.uniq)
  end
end
