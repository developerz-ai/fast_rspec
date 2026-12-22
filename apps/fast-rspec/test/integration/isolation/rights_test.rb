# frozen_string_literal: true

require_relative 'clones_helper'

# Test databases on which a run in one process is no trouble, of users who may not do everything.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class RightsTest < Minitest::Test
  include ClonesHelper

  # The names of two runs.
  def two_runs = Array.new(2) { run_workers(workers: 2) { [current_database, User.create! && User.count] } }

  def clones(name, run: nil) = Array.new(2) { |id| [id, [clone_name(name, id, run: run), 1]] }.to_h

  # `owner` is that of the database, the user who loads its schema is always the administrator. Leaves
  # Active Record connected as a role that may create databases and is no administrator.
  def as_guest(name, owner:, role: 'frs_guest')
    template('postgres', name)
    root = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
    execute("CREATE ROLE #{role} LOGIN CREATEDB PASSWORD 'pw'") unless role?(role)
    execute("ALTER DATABASE #{name} OWNER TO #{role}") if owner
    execute("GRANT ALL ON SCHEMA public TO #{role}", "GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO #{role}",
            "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO #{role}")
    connect(root.merge('username' => role, 'password' => 'pw'))
  end

  def execute(*statements) = statements.each { |sql| ActiveRecord::Base.connection.execute(sql) }

  def role?(name) = ActiveRecord::Base.connection.select_value("SELECT 1 FROM pg_roles WHERE rolname = '#{name}'")

  def test_a_postgresql_table_that_forbids_to_empty_it
    runs = in_project do
      template('postgres', 'frs_ledger_test')
      execute("CREATE FUNCTION forbid() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE 'append only'; END $$",
              'CREATE TRIGGER no_truncate BEFORE TRUNCATE ON users FOR EACH STATEMENT EXECUTE PROCEDURE forbid()')
      two_runs
    end

    assert_equal([clones('frs_ledger_test')] * 2, runs)
  end

  def test_a_postgresql_table_that_belongs_to_another_role
    runs = in_project do
      as_guest('frs_guest_test', owner: true)
      two_runs
    end

    assert_equal([clones('frs_guest_test')] * 2, runs)
  end

  # They could not be dropped.
  def test_postgresql_clones_that_belong_to_another_role_are_left_alone
    runs = in_project do
      template('postgres', 'frs_roles_test')
      first = run_workers(workers: 2) { [current_database, 1] }
      as_guest_of('frs_roles_test')
      [first, *two_runs]
    end

    assert_equal([clones('frs_roles_test'), *[clones('frs_roles_test', run: 2)] * 2], runs)
  end

  # As `as_guest`, of a database that has clones already.
  def as_guest_of(name)
    root = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
    execute("CREATE ROLE frs_guest LOGIN CREATEDB PASSWORD 'pw'") unless role?('frs_guest')
    execute("ALTER DATABASE #{name} OWNER TO frs_guest", 'ALTER TABLE users OWNER TO frs_guest',
            'ALTER TABLE posts OWNER TO frs_guest', 'ALTER TABLE schema_migrations OWNER TO frs_guest',
            'ALTER TABLE ar_internal_metadata OWNER TO frs_guest', 'GRANT ALL ON SCHEMA public TO frs_guest')
    connect(root.merge('username' => 'frs_guest', 'password' => 'pw'))
  end

  # PostgreSQL lets nobody else copy it. The schema file will do, as when it is busy.
  def test_a_postgresql_database_that_belongs_to_another_role
    message, runs = in_project do
      as_guest('frs_owned_test', owner: false)
      message = refusal { two_runs }
      FileUtils.mkdir_p('db')
      File.write('db/schema.rb',
                 'ActiveRecord::Schema.define(version: 1) { create_table(:users) { |t| t.string :name } }')
      ActiveRecord::Tasks::DatabaseTasks.db_dir = 'db'
      [message, two_runs]
    end

    assert_match(/belongs to another role.* Make frs_guest its owner \(ALTER DATABASE ... OWNER TO\)/, message)
    assert_equal([clones('frs_owned_test')] * 2, runs)
  end

  def test_a_postgresql_role_that_may_not_create_databases
    message = in_project do
      as_guest('frs_nodb_test', owner: true, role: 'frs_nodb')
      root = postgres('frs_nodb_test')
      connect(root)
      execute('ALTER ROLE frs_nodb NOCREATEDB')
      connect(root.merge('username' => 'frs_nodb', 'password' => 'pw'))
      refusal { run_workers(workers: 2) }
    end

    assert_match(/your database user may not make frs_nodb_test.\d. Allow it to create databases, or/, message)
  end

  # PostgreSQL has a hash of 64 bits since version 11, and may as well be told that this is an older one.
  def test_the_signature_of_an_old_postgresql_database
    signatures = in_project do
      template('postgres', 'frs_old_test')
      connection = ActiveRecord::Base.connection
      databases = FastRspec::Isolation::Databases.tap { |engines| engines.engine_for('postgresql') }
      session = Object.new
      session.define_singleton_method(:quote) { |value| connection.quote(value) }
      session.define_singleton_method(:rows) do |sql|
        raise 'function hashtextextended(text, integer) does not exist' if sql.include?('SUM(hashtextextended')

        connection.select_rows(sql.sub('>= 110000', '>= 990000'))
      end
      signature = lambda do
        databases::PostgresqlSignature.of(session, ['public.schema_migrations'])
      end
      before = Array.new(2) { signature.call }
      execute("INSERT INTO schema_migrations (version) VALUES ('2')")
      migrated = signature.call
      execute('ALTER TABLE users ALTER COLUMN name SET NOT NULL')
      [*before, migrated, signature.call]
    end

    assert_equal(1, signatures.first(2).uniq.size)
    assert_equal(3, signatures.uniq.size)
  end

  # Its user has all rights on the databases, and none on the server.
  def as_mysql_user(name, *statements, rights: [])
    template('mysql', name)
    execute(*statements)
    root = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
    execute("DROP USER IF EXISTS 'frs_app'@'%'", "CREATE USER 'frs_app'@'%' IDENTIFIED BY 'pw'",
            "GRANT ALL ON `#{name.gsub('_', '\\_')}%`.* TO 'frs_app'@'%'", *rights)
    connect(root.merge('username' => 'frs_app', 'password' => 'pw'))
    yield
  ensure
    connect(root)
    execute("DROP USER 'frs_app'@'%'")
  end

  # Loaded by an administrator, from a dump say.
  def test_what_another_mysql_user_has_made
    runs, made = in_project do
      as_mysql_user('frs_maker_test', 'CREATE VIEW names AS SELECT name FROM users',
                    'CREATE EVENT tidy ON SCHEDULE EVERY 1 DAY STARTS NOW() + INTERVAL 1 DAY DO DELETE FROM posts') do
        runs = two_runs
        made = run_workers(workers: 2) do
          User.connection.select_values(<<~SQL)
            SELECT definer FROM information_schema.views WHERE table_schema = database()
            UNION ALL SELECT definer FROM information_schema.events WHERE event_schema = database()
          SQL
        end
        [runs, made.values.uniq]
      end
    end

    assert_equal([clones('frs_maker_test')] * 2, runs)
    assert_equal([%w[frs_app@% frs_app@%]], made)
  end

  def test_a_mysql_procedure_whose_code_the_user_is_not_shown
    message = in_project do
      as_mysql_user('frs_hidden_test', 'CREATE PROCEDURE secret() SELECT 1') { refusal { run_workers(workers: 2) } }
    end

    assert_match(/procedure secret belongs to another user, .*GRANT SHOW_ROUTINE.*GRANT SELECT ON mysql.proc/m, message)
  end

  def test_a_mysql_server_with_a_binary_log_and_a_user_who_makes_no_triggers
    config = mysql('frs_binlog_test')
    message = in_project do
      create_database(config)
      settings = ActiveRecord::Base.connection.select_rows('SELECT @@log_bin, @@log_bin_trust_function_creators')
      next if settings != [[1, 0]]

      as_mysql_user('frs_binlog_test', 'CREATE TRIGGER t BEFORE INSERT ON users FOR EACH ROW SET NEW.name = 1') do
        refusal { run_workers(workers: 2) }
      end
    end
    skip 'the server lets everybody make triggers' unless message

    assert_match(/only administrators make its triggers.*SET GLOBAL log_bin_trust_function_creators = 1/m, message)
  end

  # Enough for clones without a mark, which nobody could tell from a database of somebody else's.
  def test_a_mysql_user_who_may_not_create_routines_is_told_and_leaves_nothing
    config = mysql('frs_rights_test')
    message, left = in_project do
      create_database(config)
      connection = ActiveRecord::Base.connection
      connection.execute("DROP USER IF EXISTS 'frs_few'@'%'")
      connection.execute("CREATE USER 'frs_few'@'%' IDENTIFIED BY 'frs_few'")
      connection.execute('GRANT SELECT, INSERT, DELETE, CREATE, DROP, ALTER, INDEX ' \
                         "ON `frs\\_rights\\_test%`.* TO 'frs_few'@'%'")
      connect(config.merge('username' => 'frs_few', 'password' => 'frs_few'))
      message = refusal { run_workers(workers: 2) }
      connect(config)
      ActiveRecord::Base.connection.execute("DROP USER 'frs_few'@'%'")
      [message, existing(ActiveRecord::Base.connection).grep(/frs_rights/)]
    end

    assert_match(/may not make frs_rights_test.\d. Allow it to create databases and routines/, message)
    assert_equal(['frs_rights_test'], left)
  end

  # Left from before a migration. No test can use it, and none may be stopped by it.
  def test_a_mysql_view_whose_table_is_gone
    runs, views = in_project do
      template('mysql', 'frs_broken_test')
      execute('CREATE TABLE old (id INT)', 'CREATE VIEW olds AS SELECT id FROM old',
              'CREATE VIEW oldest AS SELECT id FROM olds', 'CREATE VIEW names AS SELECT name FROM users',
              'DROP TABLE old')
      runs = two_runs
      [runs, run_workers(workers: 2) { User.connection.views }]
    end

    assert_equal([clones('frs_broken_test')] * 2, runs)
    assert_equal({ 0 => ['names'], 1 => ['names'] }, views)
  end
end
