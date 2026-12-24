# frozen_string_literal: true

require_relative 'cleaner_helper'

# rubocop:disable Metrics/AbcSize -- a test here is a scenario told from start to end
# Upstream's own adapter suites cover the options; these pin what is ours: that only used tables
# are touched, without that ever showing.
class DatabaseCleanerIntegrationTest < Minitest::Test
  include IsolationHelper
  include CleanerHelper

  # What becomes of the rows of two workers, and then of a try with a URL that a test has put in the variable.
  def cleaned_in_workers(server, url, allowlist)
    with_cleaner(server) do
      ENV['DATABASE_URL'] = url
      DatabaseCleaner.strategy = :truncation
      DatabaseCleaner.url_allowlist = allowlist
      run_workers(workers: 2) do
        User.create!
        [ENV.fetch('DATABASE_URL'), 'postgres://127.0.0.1/another_test'].map do |now|
          ENV['DATABASE_URL'] = now
          DatabaseCleaner.clean
          User.count
        rescue DatabaseCleaner::Safeguard::Error::UrlNotAllowed
          :refused
        end
      end.values
    end
  end

  # Every worker has a database of its own, and so another URL than the one that is on the list.
  def test_a_url_on_the_allowlist_is_good_for_the_workers_copies_and_for_nothing_else
    server = server('FAST_RSPEC_TEST_POSTGRES_URL')
    url = "#{server}/frs_cleaner_postgres_test"
    found = [[url, [url]], [server, [server]], [url, [->(allowed) { allowed.to_s.end_with?('_postgres_test') }]],
             [url, ["#{server}/other_test"]], [url, []]].map do |given, allowlist|
      cleaned_in_workers(:postgres, given, allowlist).uniq
    end

    assert_equal([*[[[0, :refused]]] * 3, *[[%i[refused refused]]] * 2], found)
  end

  def test_a_sqlite_file_on_the_allowlist_is_good_for_the_workers_copies
    url = 'sqlite3:app_test.sqlite3'

    assert_equal([[0, :refused]] * 2, cleaned_in_workers(:sqlite, url, [url]))
    assert_equal([%i[refused refused]] * 2, cleaned_in_workers(:sqlite, url, ['sqlite3:other_test.sqlite3']))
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

  # SQLite's truncation is a DELETE, so it runs them as well. It lists the tables created last first.
  def test_a_table_that_a_trigger_writes_to_while_others_are_emptied
    counts = with_cleaner(:sqlite) do |connection|
      %w[visits guests].each { |table| connection.execute("CREATE TABLE #{table} (name text)") }
      connection.execute('CREATE TRIGGER log AFTER DELETE ON guests BEGIN INSERT INTO visits VALUES (OLD.name); END')
      %i[truncation deletion].map do |strategy|
        connection.execute('DELETE FROM visits')
        connection.execute("INSERT INTO guests VALUES ('Ann')")
        DatabaseCleaner.clean_with(strategy)
        connection.select_value('SELECT COUNT(*) FROM visits')
      end
    end

    assert_equal([0, 0], counts)
  end

  # As with Active Record's `disable_referential_integrity`, which upstream wraps it in.
  def test_truncation_of_a_table_that_is_only_to_be_added_to
    counts, on = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE FUNCTION refuse() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'append-only'; END $$;
        CREATE TRIGGER no_truncate BEFORE TRUNCATE ON posts EXECUTE FUNCTION refuse();
      SQL
      Post.create!(user_id: User.create!.id)
      DatabaseCleaner.clean_with(:truncation)
      trigger = connection.select_value("SELECT tgenabled FROM pg_trigger WHERE tgname = 'no_truncate'")
      [[User.count, Post.count], trigger]
    end

    assert_equal([[0, 0], 'O'], [counts, on])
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
      db = sequel_database(url)
      db.create_table(:users) { primary_key :id }
      db.create_table(:posts) { foreign_key :user_id, :users }
      add = -> { db[:posts].insert(user_id: db[:users].insert) }
      # Sequel's users name tables by symbols, upstream's options take either.
      tables = [:truncation, { only: %i[users posts] }], [:deletion, { only: %i[posts] }]
      [:transaction, :truncation, :deletion, *tables].map do |strategy|
        DatabaseCleaner[:sequel].strategy = strategy
        DatabaseCleaner.cleaning(&add)
        [db[:users].count, db[:posts].count]
      end
    end

    assert_equal([*[[0, 0]] * 4, [1, 0]], result)
  end

  # Sequel lists tables in the order they were created.
  def test_sequel_and_a_table_that_a_trigger_writes_to
    counts = in_project do
      require 'sequel'
      require_battery('sequel')
      db = Sequel.sqlite
      %w[guests visits].each { |table| db.run("CREATE TABLE #{table} (name text)") }
      db.run('CREATE TRIGGER log AFTER DELETE ON guests BEGIN INSERT INTO visits VALUES (OLD.name); END')
      %i[truncation deletion].map do |strategy|
        db.run('DELETE FROM visits')
        db[:guests].insert(name: 'Ann')
        DatabaseCleaner[:sequel].clean_with(strategy)
        db[:visits].count
      end
    end

    assert_equal([0, 0], counts)
  end

  # A string is the name of a table to leave alone, a symbol is not. database_cleaner-sequel 2.0.2 leaves
  # and empties the same.
  def test_sequel_empties_a_table_of_migrations_that_a_symbol_names
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    result = in_project do
      db = sequel_database(url)
      db.create_table(:schema_migrations) { column :version, String }
      options = [{}, { only: ['schema_migrations'] }, { only: [:schema_migrations] }]
      %i[truncation deletion].product(options).map do |strategy|
        DatabaseCleaner[:sequel].strategy = strategy
        DatabaseCleaner.cleaning { db[:schema_migrations].insert(version: '1') }
        db[:schema_migrations].count
      end
    end

    assert_equal([1, 2, 0, 1, 2, 0], result)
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

  private

  # An empty one, with DatabaseCleaner set up for it.
  def sequel_database(url)
    require 'sequel'
    Sequel.connect("#{url}/postgres", keep_reference: false) do |db|
      db.run('DROP DATABASE IF EXISTS frs_sequel_test')
      db.run('CREATE DATABASE frs_sequel_test')
    end
    Sequel.connect("#{url}/frs_sequel_test").tap { require_battery('sequel') }
  end
end
# rubocop:enable Metrics/AbcSize
