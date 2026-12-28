# frozen_string_literal: true

require_relative 'helper'

# Several MySQL databases of one application, whose SQL may name each other.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength, Minitest/MultipleAssertions -- a test here is a scenario told from start to end
class MysqlDatabasesTest < Minitest::Test
  include IsolationHelper

  # Leaves Active Record connected to the first of two, which has the users; the second has the logs.
  def two_databases
    @main, @audit = %w[frs_main_test frs_audit_test].map { |name| mysql(name) }
    [@main, @audit].each { |config| create_database(config) } # both, before one refers to the other
    ActiveRecord::Base.connection.create_table(:logs) { |t| t.string :name }
    ActiveRecord::Base.establish_connection(@main)
    define_users
    ActiveRecord::Base.configurations = { 'test' => { 'primary' => @main, 'audit' => @audit } }
    ActiveRecord::Base.establish_connection(:primary)
    Object.const_set(:AuditRecord, Class.new(ActiveRecord::Base) do
      self.abstract_class = true
      def self.name = 'AuditRecord'
      establish_connection(:audit)
    end)
    Object.const_set(:Log, Class.new(AuditRecord) { self.table_name = 'logs' })
  end

  def execute(*statements, on: ActiveRecord::Base) = statements.each { |sql| on.connection.execute(sql) }

  def own_name = FastRspec::Runner.worker_id.to_s

  %i[fork thread].each do |pool|
    define_method(:"test_triggers_foreign_keys_and_views_reach_the_other_clone_#{pool}") do
      runs, left = in_project do
        two_databases
        execute('CREATE TRIGGER log_users AFTER INSERT ON users FOR EACH ROW ' \
                'INSERT INTO frs_audit_test.logs (name) VALUES (NEW.name)',
                'ALTER TABLE posts ADD COLUMN log_id BIGINT, ' \
                'ADD CONSTRAINT logged FOREIGN KEY (log_id) REFERENCES frs_audit_test.logs (id)')
        execute('CREATE FUNCTION shout(name TEXT) RETURNS TEXT DETERMINISTIC RETURN UPPER(name)')
        execute('CREATE VIEW b_names AS SELECT name FROM logs', 'CREATE VIEW a_names AS SELECT name FROM b_names',
                'CREATE VIEW c_names AS SELECT frs_main_test.shout(name) AS name FROM frs_main_test.users',
                on: AuditRecord)
        # Back and forth, and none of these can be made before the one it reads.
        execute('CREATE VIEW d_names AS SELECT name FROM frs_audit_test.c_names')
        execute('CREATE VIEW e_names AS SELECT name FROM frs_main_test.d_names', on: AuditRecord)
        execute('CREATE VIEW all_names AS ' \
                'SELECT name FROM frs_audit_test.a_names UNION ALL SELECT name FROM frs_audit_test.e_names')
        runs = Array.new(2) do
          run_workers(workers: 2, pool: pool) do
            User.create!(name: own_name)
            Post.create!(log_id: Log.first.id)
            [Log.pluck(:name), User.connection.select_values('SELECT name FROM all_names')]
          end
        end
        [runs, [User.count, Log.count]]
      end
      expected = { 0 => [%w[0], %w[0 0]], 1 => [%w[1], %w[1 1]] }

      assert_equal([[expected, expected], [0, 0]], [runs, left])
    end
  end

  # One server stands for two here, by saying something else of itself under each address. The names of a run's
  # clones need not be the same on both.
  def test_a_table_name_with_the_database_leads_to_the_clone_on_the_models_own_server
    names = in_project do
      create_database(config = mysql('frs_servers_test'))
      define_users
      ActiveRecord::Base.configurations = { 'test' => { 'one' => config, 'two' => config.merge('host' => 'localhost') } }
      ActiveRecord::Base.establish_connection(:one)
      Object.const_set(:Guest, Class.new(ActiveRecord::Base) { def self.name = 'Guest' })
      Guest.establish_connection(:two)
      # Of a database that has no clone, on the first of the two and on one that nobody knows.
      shared = config.merge('database' => 'mysql', 'database_tasks' => false)
      others = { near: shared,
                 far: shared.merge('port' => config['port'].to_s, 'host' => '127.1') }.map do |name, settings|
        Class.new(ActiveRecord::Base) { define_singleton_method(:name) { name.to_s.capitalize } }
             .tap { |model| model.establish_connection(settings) }
      end
      [User, Guest, *others].each { |model| model.table_name = 'frs_servers_test.users' }
      engine = FastRspec::Isolation::Databases::Mysql
      engine.singleton_class.prepend(Module.new do
        def server_id(session) = [*super, session.connection.pool.db_config.host]
      end)
      engine.prepend(Module.new do
        def clone_name(id, run) = super(id, identity.include?('localhost') ? run + 1 : run)
      end)
      run_workers(workers: 2) do
        [User, Guest].each(&:create!)
        [User, Guest, *others].map(&:table_name)
      end
    end

    names.each do |id, (one, two, near, far)|
      assert_match(/\Afrs_servers_test.#{id}\.users\z/, one)
      assert_match(/\Afrs_servers_test_run2.#{id}\.users\z/, two)
      assert_equal(one, near)
      assert_equal('frs_servers_test.users', far)
    end
  end

  # Of a database that has no clone, by another address than the one that has: each worker asks the server.
  def test_a_table_name_with_the_database_where_the_model_has_another_address_of_the_server
    names, rows, said = in_project do
      create_database(config = mysql('frs_address_test'))
      define_users
      ActiveRecord::Base.configurations = { 'test' => { 'primary' => config } }
      other = config.merge('host' => 'localhost', 'database' => 'mysql', 'database_tasks' => false)
      { Near: other, Gone: other.merge('port' => 1) }.each do |name, settings|
        Object.const_set(name, Class.new(ActiveRecord::Base) { self.table_name = 'frs_address_test.users' })
              .establish_connection(settings)
      end
      names = nil
      _out, said = capture_subprocess_io do
        names = run_workers(workers: 2) { Near.create! && [Near, Gone].map(&:table_name) }
      end
      [names, User.count, said]
    end

    names.each do |id, (near, gone)|
      assert_match(/\Afrs_address_test.#{id}\.users\z/, near)
      assert_equal('frs_address_test.users', gone)
    end

    assert_equal(0, rows)
    assert_match(/workers share mysql, which cannot be reached/, said)
  end

  # As on Windows and macOS. The server here need not do so: our names are in lower case then.
  def test_a_table_name_with_the_database_in_another_case
    names = in_project do
      create_database(mysql('frs_folded_test'))
      define_users
      User.table_name = 'FRS_FOLDED_TEST.users'
      FastRspec::Isolation::Databases::Mysql.prepend(Module.new { def folds_case?(_session) = true })
      run_workers(workers: 2) { User.create! && User.table_name }
    end

    names.each { |id, name| assert_match(/\Afrs_folded_test.#{id}\.users\z/, name) }
  end

  # The clone of the first must not refer to the other's while that still has the old type.
  def test_a_migration_of_both_ends_of_a_foreign_key
    types = in_project do
      two_databases
      execute('ALTER TABLE posts ADD COLUMN log_id BIGINT, ' \
              'ADD CONSTRAINT logged FOREIGN KEY (log_id) REFERENCES frs_audit_test.logs (id)')
      run_workers(workers: 2)
      execute('ALTER TABLE posts DROP FOREIGN KEY logged, MODIFY log_id INT')
      execute('ALTER TABLE logs MODIFY id INT AUTO_INCREMENT', on: AuditRecord)
      execute('ALTER TABLE posts ADD CONSTRAINT logged FOREIGN KEY (log_id) REFERENCES frs_audit_test.logs (id)')
      run_workers(workers: 2) { [Post, Log].zip(%w[log_id id]).map { |model, name| model.columns_hash[name].sql_type } }
    end

    types.each_value { |both| both.each { |type| assert_match(/\Aint/, type) } }
  end

  # The usual way to join tables of two databases.
  def test_a_table_name_with_the_database_in_it
    results, message, left = in_project do
      two_databases
      name = "#{AuditRecord.connection_db_config.database}.logs"
      Object.const_set(:JoinableLog, Class.new(ActiveRecord::Base) { self.table_name = name })
      results = run_workers(workers: 2) do
        User.create!(name: own_name)
        JoinableLog.create!(name: own_name)
        joined = User.joins("JOIN #{JoinableLog.quoted_table_name} l ON l.name = users.name")
        [JoinableLog.pluck(:name), joined.count]
      end
      message = begin
        run_workers(workers: 2, pool: :thread)
      rescue StandardError => e
        e.message
      end
      [results, message, Log.count]
    end

    assert_equal({ 0 => [%w[0], 1], 1 => [%w[1], 1] }, results)
    assert_match(/JoinableLog.table_name is frs_audit_test.logs, and every worker has a frs_audit_test/, message)
    assert_equal(0, left)
  end

  # As strict as with a database's own name: a wrong guess ends in the template.
  def test_the_name_of_another_database_in_a_string_is_refused
    message = in_project do
      two_databases
      execute("CREATE PROCEDURE note() BEGIN SET @s = 'DELETE FROM frs_audit_test.logs'; PREPARE s FROM @s; END")
      error = assert_raises(FastRspec::Isolation::Error) { run_workers(workers: 2) }
      error.message
    end

    assert_includes(message, 'names frs_audit_test in a string, which may be SQL to run')
  end

  # Every CREATE TABLE and TRUNCATE waits for the disk: a migration of one table must not cost a hundred.
  def test_only_what_has_changed_is_made_anew
    first, second = in_project do
      create_database(mysql('frs_partly_test'))
      define_users
      execute('CREATE TABLE tags (name TEXT) COLLATE utf8mb4_unicode_ci', # which SHOW CREATE has in two ways
              'CREATE TRIGGER greet BEFORE INSERT ON users FOR EACH ROW SET NEW.name = CONCAT("hi ", NEW.name)',
              "INSERT INTO users (name) VALUES ('seed')")
      look = lambda do
        User.create!(name: 'ann') && Post.create!
        made = User.connection.select_rows('SELECT table_name, create_time FROM information_schema.tables ' \
                                           "WHERE table_schema = database() AND table_type = 'BASE TABLE'").to_h
        [made, User.order(:id).pluck(:id, :name), Post.pluck(:id), User.connection.columns('posts').size]
      end
      first = run_workers(workers: 2, &look)
      sleep 1 # what a table is told by is the second it was made in
      execute('ALTER TABLE posts ADD COLUMN title VARCHAR(20)')
      [first, run_workers(workers: 2, &look)]
    end

    2.times do |id|
      unchanged = %w[tags schema_migrations ar_internal_metadata]

      assert_equal(first[id][0].slice(*unchanged), second[id][0].slice(*unchanged))
      refute_equal(first[id][0]['posts'], second[id][0]['posts'])
      assert_equal([[[1, 'hi seed'], [2, 'hi ann']], [1]], second[id][1, 2])
      assert_equal([2, 3], [first[id][3], second[id][3]])
    end
  end

  # What a test did to the clone's own schema is undone.
  def test_a_clone_that_a_test_has_changed
    results = in_project do
      create_database(mysql('frs_altered_test'))
      define_users
      execute('CREATE VIEW names AS SELECT name FROM users')
      Array.new(2) do
        run_workers(workers: 2) do
          tables = [User.connection.data_sources.sort, User.connection.columns('users').size]
          execute('CREATE TABLE extra (id INT)', 'DROP VIEW names', 'ALTER TABLE users ADD COLUMN age INT',
                  'DROP TABLE posts')
          tables
        end
      end
    end

    assert_equal([[%w[ar_internal_metadata names posts schema_migrations users], 2]], results.flat_map(&:values).uniq)
  end

  # Too many rows to delete them one by one.
  def test_a_big_table_starts_over
    counts = in_project do
      create_database(mysql('frs_big_test'))
      define_users
      Array.new(2) do
        run_workers(workers: 2) do
          found = User.count
          User.insert_all!(Array.new(1500) { { name: 'x' } })
          [found, User.minimum(:id)]
        end
      end
    end

    assert_equal([[0, 1]], counts.flat_map(&:values).uniq)
  end

  # The default since MySQL 9.5. Tables of another engine may then have no part in a transaction.
  def test_tables_without_transactions_on_a_server_that_insists_on_gtid
    counts = in_project do
      create_database(mysql('frs_gtid_test'))
      define_users
      next if ActiveRecord::Base.connection.select_value('SELECT VERSION()').include?('MariaDB')

      execute('CREATE TABLE notes (id BIGINT AUTO_INCREMENT PRIMARY KEY) ENGINE = MyISAM',
              'INSERT INTO notes VALUES (1)', 'INSERT INTO users (id) VALUES (1)')
      note = Object.const_set(:Note, Class.new(ActiveRecord::Base))
      before = ActiveRecord::Base.connection.select_value('SELECT @@GLOBAL.enforce_gtid_consistency')
      execute('SET GLOBAL enforce_gtid_consistency = ON')
      Array.new(2) { run_workers(workers: 2) { [User.count, note.count, note.create!.id] } }
    ensure
      execute("SET GLOBAL enforce_gtid_consistency = '#{before}'") if before
    end
    skip 'MariaDB has another kind of GTID' unless counts

    assert_equal([[1, 1, 2]], counts.flat_map(&:values).uniq)
  end

  def test_mariadb_sequences_and_versioned_tables
    results = in_project do
      create_database(mysql('frs_maria_test'))
      define_users
      next unless ActiveRecord::Base.connection.select_value('SELECT VERSION()').include?('MariaDB')

      execute('CREATE SEQUENCE numbers',
              'CREATE TABLE orders (id BIGINT DEFAULT NEXTVAL(numbers) PRIMARY KEY, name TEXT) WITH SYSTEM VERSIONING')
      Array.new(2) do
        run_workers(workers: 2) do
          execute("INSERT INTO orders (name) VALUES ('ann')")
          User.connection.select_rows('SELECT id, name FROM orders')
        end
      end
    end
    skip 'not a MariaDB server' unless results

    assert_equal([[[1, 'ann']]], results.flat_map(&:values).uniq)
  end
end
