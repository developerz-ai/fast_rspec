# frozen_string_literal: true

require_relative 'helper'

# rubocop:disable Metrics/AbcSize -- a test here is a scenario told from start to end
# Upstream's own adapter suites cover the options; these pin what is ours: that only used tables
# are touched, without that ever showing.
class DatabaseCleanerIntegrationTest < Minitest::Test
  include IsolationHelper

  COMPAT = File.expand_path('../../../lib/compat', __dir__)

  def with_cleaner(server)
    config = public_send(server, "frs_cleaner_#{server}_test") unless server == :sqlite
    in_project do
      if config
        create_database(config)
      else
        load_active_record
        ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: 'app_test.sqlite3')
      end
      define_users
      ActiveRecord::Schema.define(version: 2) { create_table(:idle) }
      require_battery('active_record')
      yield User.connection
    end
  end

  def require_battery(name)
    $LOAD_PATH.unshift(COMPAT)
    require "database_cleaner/#{name}"
  end

  def sql_during(&)
    statements = []
    ActiveSupport::Notifications.subscribed(->(*, payload) { statements << payload[:sql] }, 'sql.active_record', &)
    statements.join("\n")
  end

  %i[postgres mysql sqlite].each do |server|
    define_method(:"test_truncation_empties_used_tables_only_#{server}") do
      counts, next_id, rolled_back_id, versions, touched = with_cleaner(server) do |connection|
        DatabaseCleaner.strategy = :truncation
        user = User.create!
        Post.create!(user_id: user.id)
        sql = sql_during { DatabaseCleaner.clean }
        counts = [User.count, Post.count]
        next_id = User.create!.id
        DatabaseCleaner.clean
        User.transaction { User.create! && raise(ActiveRecord::Rollback) }
        DatabaseCleaner.clean
        versions = connection.select_value('SELECT COUNT(*) FROM schema_migrations').to_i
        [counts, next_id, User.create!.id, versions, sql[/^\s*(TRUNCATE|DELETE)[^;]*idle/]]
      end

      assert_equal([0, 0], counts)
      assert_equal([1, 1], [next_id, rolled_back_id])
      assert_operator(versions, :>, 0)
      assert_nil(touched)
    end

    define_method(:"test_deletion_keeps_ids_going_#{server}") do
      result = with_cleaner(server) do
        DatabaseCleaner.strategy = :deletion
        Post.create!(user_id: User.create!.id)
        DatabaseCleaner.clean
        [User.count, Post.count, User.create!.id]
      end

      assert_equal([0, 0, 2], result)
    end

    define_method(:"test_transaction_#{server}") do
      result = with_cleaner(server) do
        User.create!(name: 'before')
        DatabaseCleaner.cleaning { User.transaction { User.create! } }
        [User.pluck(:name), User.connection.open_transactions]
      end

      assert_equal([['before'], 0], result)
    end
  end

  def test_postgresql_truncates_when_a_delete_would_show
    fired, refused = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE audits (id serial);
        CREATE FUNCTION audit() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO audits DEFAULT VALUES; RETURN OLD; END';
        CREATE TRIGGER audit AFTER DELETE ON users FOR EACH ROW EXECUTE FUNCTION audit();
      SQL
      User.create!
      DatabaseCleaner.clean_with(:truncation)
      fired = connection.select_value('SELECT COUNT(*) FROM audits')
      User.create!
      refused = begin
        DatabaseCleaner.clean_with(:truncation, except: %w[posts])
        false
      rescue ActiveRecord::StatementInvalid
        true
      end
      [fired, refused]
    end

    assert_equal(0, fired)
    assert(refused, 'posts references users: leaving it out must fail as TRUNCATE does')
  end

  # A DELETE's setval would outlive the rollback that brings the rows back.
  def test_postgresql_truncation_rolls_back_with_its_transaction
    result = with_cleaner(:postgres) do |connection|
      User.create!
      connection.transaction do
        DatabaseCleaner.clean_with(:truncation)
        raise ActiveRecord::Rollback
      end
      [User.count, User.create!.id]
    end

    assert_equal([1, 2], result)
  end

  # Row security hides rows from a DELETE, never from TRUNCATE.
  def test_postgresql_truncates_tables_with_row_security
    left = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE secrets (name text);
        INSERT INTO secrets VALUES ('hidden');
        ALTER TABLE secrets ENABLE ROW LEVEL SECURITY;
        DROP ROLE IF EXISTS frs_cleaner_rls;
        CREATE ROLE frs_cleaner_rls;
        GRANT SELECT, DELETE, TRUNCATE ON secrets TO frs_cleaner_rls;
        SET ROLE frs_cleaner_rls;
      SQL
      DatabaseCleaner.clean_with(:truncation, only: %w[secrets])
      connection.execute('RESET ROLE')
      left = connection.select_value('SELECT COUNT(*) FROM secrets')
      connection.execute('DROP OWNED BY frs_cleaner_rls; DROP ROLE frs_cleaner_rls')
      left
    end

    assert_equal(0, left)
  end

  # `audit` is not on the search path. A DELETE would cascade into it, where TRUNCATE refuses.
  def test_postgresql_tables_of_the_same_name_in_two_schemas_are_two_tables
    refused, kept, cleaned = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE accounts (id serial PRIMARY KEY);
        CREATE SCHEMA audit;
        CREATE TABLE audit.accounts (account_id int REFERENCES accounts ON DELETE CASCADE);
        INSERT INTO accounts DEFAULT VALUES;
        INSERT INTO audit.accounts VALUES (1);
      SQL
      count = -> { connection.select_value('SELECT COUNT(*) FROM audit.accounts') }
      refused = begin
        DatabaseCleaner.clean_with(:truncation, only: %w[accounts])
        nil
      rescue ActiveRecord::StatementInvalid => e
        e.message[/cannot truncate a table referenced in a foreign key constraint/]
      end
      kept = count.call
      DatabaseCleaner.clean_with(:truncation, only: %w[audit.accounts])
      [refused, kept, count.call]
    end

    assert_equal(['cannot truncate a table referenced in a foreign key constraint', 1, 0], [refused, kept, cleaned])
  end

  # Only the partitions hold rows; naming the parent must still empty them.
  def test_postgresql_cleans_a_partitioned_table_by_its_name
    counts = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE events (at date NOT NULL) PARTITION BY RANGE (at);
        CREATE TABLE events_2026 PARTITION OF events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
      SQL
      add_event = -> { connection.execute("INSERT INTO events VALUES ('2026-06-01')") }
      count = -> { connection.select_value('SELECT COUNT(*) FROM events') }
      add_event.call
      DatabaseCleaner.clean_with(:truncation, only: %w[events])
      truncated = count.call
      add_event.call
      DatabaseCleaner.clean_with(:deletion, only: %w[events], pre_count: true)
      [truncated, count.call]
    end

    assert_equal([0, 0], counts)
  end

  # A DELETE through the parent would fire it.
  def test_postgresql_truncates_a_parent_whose_partition_has_a_trigger
    fired = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE audits (id serial);
        CREATE FUNCTION audit() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO audits DEFAULT VALUES; RETURN OLD; END';
        CREATE TABLE events (at date NOT NULL) PARTITION BY RANGE (at);
        CREATE TABLE events_2026 PARTITION OF events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
        CREATE TRIGGER audit AFTER DELETE ON events_2026 FOR EACH ROW EXECUTE FUNCTION audit();
        INSERT INTO events VALUES ('2026-06-01');
      SQL
      DatabaseCleaner.clean_with(:truncation, only: %w[events])
      [connection.select_value('SELECT COUNT(*) FROM events'), connection.select_value('SELECT COUNT(*) FROM audits')]
    end

    assert_equal([0, 0], fired)
  end

  def test_workers_that_are_threads_do_not_share_transactions
    results = in_project do
      load_active_record
      ActiveRecord::Base.configurations = { 'test' => { 'adapter' => 'sqlite3', 'database' => 'app_test.sqlite3' } }
      ActiveRecord::Base.establish_connection(:test)
      define_users
      require_battery('active_record')
      FastRspec::Batteries::DatabaseCleaner::Wiring.install!
      leaked = Thread::Queue.new
      work = lambda do |_|
        DatabaseCleaner.cleaning do
          User.create!
          sleep 0.02
          leaked << User.count unless User.count == 1
        end
      end
      run_workers(pool: :thread, work: work) { [User.count, leaked.size] }
    end

    assert_equal([[0, 0]], results.values.uniq)
  end

  def test_a_named_database_is_the_workers_own
    results = in_project do
      load_active_record
      ActiveRecord::Base.configurations = { 'test' => %w[primary other].to_h do |name|
        [name, { 'adapter' => 'sqlite3', 'database' => "#{name}_test.sqlite3" }]
      end }
      Object.const_set(:Other, Class.new(ActiveRecord::Base) { self.abstract_class = true })
      Other.establish_connection(:other)
      Other.connection.create_table(:things)
      Object.const_set(:Thing, Class.new(Other))
      ActiveRecord::Base.establish_connection(:primary)
      require_battery('active_record')
      DatabaseCleaner[:active_record, db: :other].strategy = :deletion
      run_workers do
        Thing.create!
        DatabaseCleaner[:active_record, db: :other].clean
        [Thing.count, ActiveRecord::Base.connection_db_config.name]
      end
    end

    assert_equal([[0, 'primary']], results.values.uniq)
  end

  def test_sequel
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    result = in_project do
      require 'sequel'
      Sequel.connect("#{url}/postgres", keep_reference: false) do |db|
        db.run('DROP DATABASE IF EXISTS frs_sequel_test')
        db.run('CREATE DATABASE frs_sequel_test')
      end
      db = Sequel.connect("#{url}/frs_sequel_test")
      db.create_table(:users) { primary_key :id }
      db.create_table(:posts) { foreign_key :user_id, :users }
      require_battery('sequel')
      add = -> { db[:posts].insert(user_id: db[:users].insert) }
      %i[transaction truncation deletion].map do |strategy|
        DatabaseCleaner[:sequel].strategy = strategy
        DatabaseCleaner.cleaning(&add)
        [db[:users].count, db[:posts].count]
      end
    end

    assert_equal([[0, 0]] * 3, result)
  end

  def test_no_upstream_file_is_loaded
    loaded = in_project do
      require 'active_record'
      require 'sequel'
      require 'redis'
      %w[active_record sequel redis].each { |name| require_battery(name) }
      require 'database_cleaner-core'
      ActiveRecord::Base.name
      $LOADED_FEATURES.grep(%r{/lib/database_cleaner}).reject { |file| file.include?('/apps/fast-rspec/lib/') }
    end

    assert_equal([], loaded)
  end
end
# rubocop:enable Metrics/AbcSize
