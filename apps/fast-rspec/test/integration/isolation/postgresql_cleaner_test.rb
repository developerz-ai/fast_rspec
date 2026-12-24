# frozen_string_literal: true

require_relative 'cleaner_helper'

# Truncation deletes instead where that is quicker and nobody can tell. These are the cases where
# somebody could.
class PostgresqlCleanerTest < Minitest::Test
  include IsolationHelper
  include CleanerHelper

  def test_truncates_when_a_delete_would_show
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

  # `posts` references `users`, and TRUNCATE insists on having it named too.
  def test_pre_count_leaves_no_table_out_that_references_a_used_one
    counts = with_cleaner(:postgres) do
      User.create!
      DatabaseCleaner.clean_with(:truncation, pre_count: true)
      [User.count, User.create!.id]
    end

    assert_equal([0, 1], counts)
  end

  # A DELETE's setval would outlive the rollback that brings the rows back.
  def test_truncation_rolls_back_with_its_transaction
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

  # Above a cost of 100,000 the server compiles a query, unless told otherwise, and for this one that takes a
  # second or two. Every time, and most apps have more than 75 tables.
  def test_looking_for_used_tables_is_too_cheap_to_be_compiled
    cost = with_cleaner(:postgres) do |connection|
      names = Array.new(300) { |number| "t#{number}" }
      connection.execute(names.each_with_index.map do |name, number|
        "CREATE TABLE #{name} (id serial PRIMARY KEY, other int REFERENCES t#{number / 2})"
      end.join(';'))
      list = DatabaseCleaner::TableUsage.postgresql_list(names) { |name| connection.quote(name) }
      query = format(DatabaseCleaner::TableUsage::POSTGRESQL_TRUNCATION_PLAN, tables: list)
      connection.select_value("EXPLAIN #{query}")[/cost=[\d.]+\.\.([\d.]+)/, 1].to_f
    end

    assert_operator(cost, :<, 50_000)
  end

  # Row security hides rows from a DELETE, never from TRUNCATE.
  def test_truncates_tables_with_row_security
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
  def test_tables_of_the_same_name_in_two_schemas_are_two_tables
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

  # What references a child of an inherited table is only seen from the child.
  def test_never_deletes_from_an_inherited_table
    refused, kept, cleaned = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE people (id int);
        CREATE TABLE admins (PRIMARY KEY (id)) INHERITS (people);
        CREATE TABLE badges (admin_id int REFERENCES admins ON DELETE CASCADE);
        INSERT INTO admins VALUES (1);
        INSERT INTO badges VALUES (1);
      SQL
      count = -> { connection.select_value('SELECT (SELECT COUNT(*) FROM people) + (SELECT COUNT(*) FROM badges)') }
      refused = begin
        DatabaseCleaner.clean_with(:truncation, only: %w[people])
        nil
      rescue ActiveRecord::StatementInvalid => e
        e.message[/cannot truncate a table referenced in a foreign key constraint/]
      end
      kept = count.call
      DatabaseCleaner.clean_with(:truncation, only: %w[people badges])
      [refused, kept, count.call]
    end

    assert_equal(['cannot truncate a table referenced in a foreign key constraint', 2, 0], [refused, kept, cleaned])
  end

  # Only the partitions hold rows; naming the parent must still empty them.
  def test_cleans_a_partitioned_table_by_its_name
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
  def test_truncates_a_parent_whose_partition_has_a_trigger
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

  # An append-only table has one like this, and PostgreSQL refuses a DELETE that is part of a larger statement
  # where there is one.
  def test_truncates_a_table_with_a_rule_against_deletes
    left = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        CREATE TABLE events (id serial);
        CREATE RULE keep AS ON DELETE TO events DO INSTEAD NOTHING;
        INSERT INTO events DEFAULT VALUES;
      SQL
      DatabaseCleaner.clean_with(:truncation)
      connection.select_value('SELECT COUNT(*) FROM events')
    end

    assert_equal(0, left)
  end

  DEFERRED = <<~SQL
    CREATE TABLE owners (id serial PRIMARY KEY);
    CREATE TABLE pets (owner_id int REFERENCES owners DEFERRABLE INITIALLY DEFERRED);
  SQL

  # What a deferred foreign key has to check holds up any ALTER TABLE until the transaction ends.
  def test_deletes_while_a_deferred_foreign_key_waits
    left = with_cleaner(:postgres) do |connection|
      connection.execute(DEFERRED)
      connection.transaction do
        connection.execute('INSERT INTO owners DEFAULT VALUES; INSERT INTO pets VALUES (1)')
        DatabaseCleaner.clean_with(:deletion)
      end
      connection.select_value('SELECT (SELECT COUNT(*) FROM owners) + (SELECT COUNT(*) FROM pets)')
    end

    assert_equal(0, left)
  end

  # Triggers stay on for whoever is no superuser, and may write to a table that was empty.
  def test_deletes_as_a_role_that_cannot_switch_triggers_off
    left = with_cleaner(:postgres) do |connection|
      connection.execute(<<~SQL)
        #{DEFERRED}
        CREATE TABLE visits (id serial);
        CREATE FUNCTION log() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO visits DEFAULT VALUES; RETURN OLD; END';
        CREATE TRIGGER log AFTER DELETE ON owners FOR EACH ROW EXECUTE FUNCTION log();
        DROP ROLE IF EXISTS frs_cleaner_owner; CREATE ROLE frs_cleaner_owner;
        ALTER TABLE owners OWNER TO frs_cleaner_owner;
        ALTER TABLE pets OWNER TO frs_cleaner_owner;
        ALTER TABLE visits OWNER TO frs_cleaner_owner;
        SET ROLE frs_cleaner_owner;
        INSERT INTO owners DEFAULT VALUES;
        INSERT INTO pets VALUES (1);
      SQL
      DatabaseCleaner.clean_with(:deletion, except: %w[users posts idle])
      connection.execute('RESET ROLE')
      left = %w[owners pets visits].map { |table| connection.select_value("SELECT COUNT(*) FROM #{table}") }
      connection.execute('DROP OWNED BY frs_cleaner_owner; DROP ROLE frs_cleaner_owner')
      left
    end

    assert_equal([0, 0, 0], left)
  end
end
