# frozen_string_literal: true

require_relative 'runs_helper'

# What goes when a PostgreSQL clone is emptied, and what is not ours to delete.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class EmptyingTest < Minitest::Test
  include RunsHelper

  # What inherits from a table may be in another database, and that is not ours to empty.
  def test_a_foreign_table_that_inherits_from_one_a_test_has_used
    seen, left = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_heirs_test')
      config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      elsewhere(config)
      execute('CREATE TABLE orders (id bigint, name text)',
              "CREATE FOREIGN TABLE old_orders () INHERITS (orders) SERVER elsewhere OPTIONS (table_name 'orders')")
      seen = [false, true].map do |schema_only|
        FastRspec::Isolation::Databases.schema_only = schema_only
        runs(3, -> { value('SELECT array_agg(name) FROM orders') }) { execute("INSERT INTO orders VALUES (1, 'left')") }
      end
      [seen, rows_of(config, 'frs_elsewhere')]
    end

    assert_equal(['precious'], left)
    assert_equal(['{precious}'], seen.flatten.uniq)
  end

  # TRUNCATE wants the partitioned table named as well, and takes no ONLY for it. By runs of a kind: with the
  # template's rows, of which there are some or none, and as Rails divides them.
  { 'an_empty_template' => [false, 0], 'a_template_with_rows' => [false, 2], 'only_the_schema' => [true, 0] }
    .each do |what, (schema_only, rows)|
    define_method(:"test_partitions_that_refer_to_a_used_table_and_one_that_refers_to_itself_with_#{what}") do
      skip_without_partitions
      seen = in_project do
        require 'active_record/test_databases'
        template('postgres', 'frs_parts_test')
        execute('CREATE TABLE staff (id serial PRIMARY KEY, boss_id int REFERENCES staff)',
                'CREATE TABLE logs (id int, staff_id int REFERENCES staff) PARTITION BY LIST (id)',
                'CREATE TABLE logs_1 PARTITION OF logs FOR VALUES IN (1)')
        write = ['INSERT INTO staff DEFAULT VALUES', 'INSERT INTO staff (boss_id) SELECT MAX(id) FROM staff',
                 'INSERT INTO logs SELECT 1, id FROM staff']
        execute(*write) unless what == 'an_empty_template'
        FastRspec::Isolation::Databases.schema_only = schema_only
        count = -> { [value('SELECT COUNT(*) FROM staff'), value('SELECT COUNT(*) FROM logs')] }
        [runs(3, count) { execute(*write) }, runs(1, lambda {
          value('INSERT INTO staff DEFAULT VALUES RETURNING id')
        }) { nil }]
      end

      assert_equal([[rows, rows]], seen.first.flatten(1).uniq)
      assert_equal([[rows + 1] * 2], seen.last)
    end
  end

  # What a partition that lies elsewhere has is not ours, whatever happens to the others and to what refers to them.
  def test_a_partition_that_is_a_foreign_table
    skip_without_partitions
    seen, left = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_far_test')
      config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      elsewhere(config)
      execute('CREATE TABLE logs (id bigint, name text) PARTITION BY LIST (name)',
              "CREATE TABLE logs_1 PARTITION OF logs FOR VALUES IN ('left')",
              'CREATE FOREIGN TABLE logs_2 PARTITION OF logs DEFAULT SERVER elsewhere OPTIONS (table_name \'orders\')')
      seen = [false, true].map do |schema_only|
        FastRspec::Isolation::Databases.schema_only = schema_only
        runs(3, -> { value('SELECT array_agg(name) FROM logs') }) { execute("INSERT INTO logs VALUES (1, 'left')") }
      end
      [seen, rows_of(config, 'frs_elsewhere')]
    end

    assert_equal(['precious'], left)
    assert_equal(['{precious}'], seen.flatten.uniq)
  end

  def skip_without_partitions
    version = in_project do
      template('postgres', 'frs_version_test')
      value('SHOW server_version_num').to_i
    end
    skip 'foreign keys of partitioned tables came with PostgreSQL 11' if version < 110_000
  end

  # TimescaleDB refuses ONLY for its tables, which have ordinary heirs, empty ones among them.
  def test_only_is_said_of_a_table_with_an_heir_that_has_to_stay
    named = in_project do
      template('postgres', 'frs_naming_test')
      elsewhere(ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys)
      execute('CREATE TABLE plain (id int)', 'CREATE TABLE plain_filled () INHERITS (plain)',
              'CREATE TABLE plain_empty () INHERITS (plain)', 'INSERT INTO plain_filled VALUES (1)',
              'CREATE TABLE seeded (id int)', 'CREATE TABLE middle () INHERITS (seeded)',
              'CREATE TABLE seeds () INHERITS (middle)', 'CREATE TABLE far (id bigint, name text)',
              "CREATE FOREIGN TABLE orders () INHERITS (far) SERVER elsewhere OPTIONS (table_name 'orders')")
      [%w[plain], %w[plain_filled], %w[seeded middle], %w[far]].map do |tables|
        naming(tables.map { |table| "public.#{table}" }, seeds: ['public.seeds'])
      end
    end

    assert_equal([%w[public.plain public.plain_empty public.plain_filled], ['public.plain_filled'],
                  ['ONLY public.middle', 'ONLY public.seeded'], ['ONLY public.far']], named)
  end

  def naming(tables, seeds:)
    own = engine
    own.instance_variable_set(:@seeded, seeds)
    own.__send__(:with_references, session, tables).values.sort
  end

  def databases = FastRspec::Isolation::Databases

  def engine = databases.engine_for('postgresql').allocate

  def session = databases::ActiveRecordStore::Connector::Session.new(ActiveRecord::Base.connection)

  def test_rows_of_the_template_in_a_table_that_inherits_from_a_used_one
    seen = in_project do
      template('postgres', 'frs_heir_test')
      execute('CREATE TABLE old_users () INHERITS (users)', "INSERT INTO old_users (id, name) VALUES (1, 'seed')")
      see = -> { [value(DATABASE), value('SELECT array_agg(name) FROM users')] }
      runs(3, see) { execute("INSERT INTO users (name) VALUES ('left')") }
    end

    assert_equal(1, seen.uniq.size, seen.inspect)
    assert_equal(['{seed}'], seen.flatten(1).map(&:last).uniq)
  end

  # An app's own may do anything, in another database as well. They are what they were for the tests.
  def test_no_trigger_goes_off_when_a_clone_is_emptied
    seen, left = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_triggers_test')
      config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      elsewhere(config)
      forget_orders_with('users')
      execute(*%w[ALWAYS REPLICA].map do |mode|
        ["CREATE TRIGGER #{mode} BEFORE TRUNCATE ON users FOR EACH STATEMENT EXECUTE PROCEDURE forget()",
         "ALTER TABLE users ENABLE #{mode} TRIGGER #{mode}"]
      end.flatten)
      modes = "SELECT string_agg(tgenabled::text, '' ORDER BY tgname) FROM pg_trigger WHERE NOT tgisinternal"
      seen = [false, true].map do |schema_only|
        FastRspec::Isolation::Databases.schema_only = schema_only
        runs(3, -> { [value(DATABASE), User.count, value(modes)] }) { User.create! }
      end
      User.create!
      seen << runs(1, -> { [User.count, value(modes)] }) { nil }
      [seen, rows_of(config, 'frs_elsewhere')]
    end

    assert_equal(['precious'], left)
    assert_equal([[0, 'AOR']], seen.flatten(2).map { |*, count, modes| [count, modes] }.uniq)
    assert_equal(1, seen.first.uniq.size, seen.inspect)
  end

  # A trigger that deletes what is in the other database.
  def forget_orders_with(table)
    execute("CREATE FOREIGN TABLE orders (id bigint, name text) SERVER elsewhere OPTIONS (table_name 'orders')",
            'CREATE FUNCTION forget() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS ' \
            '$$ BEGIN DELETE FROM public.orders; RETURN NULL; END $$',
            "CREATE TRIGGER forgets AFTER TRUNCATE ON #{table} FOR EACH STATEMENT EXECUTE PROCEDURE forget()")
  end

  # One that may empty a table, and not alter it: then it is a new copy, with the trigger as it was. Where that is not
  # to have the template's rows, there has to be another way to make it.
  def test_a_trigger_that_the_role_may_not_turn_off
    seen, message, left = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_granted_test')
      root = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      elsewhere(root)
      execute('CREATE TABLE notes (name text)')
      forget_orders_with('notes')
      as_owner(root)
      see = -> { [value(DATABASE), value('SELECT COUNT(*) FROM notes'), value('SELECT tgenabled FROM pg_trigger')] }
      seen = runs(2, see) { execute("INSERT INTO notes VALUES ('left')") }
      FastRspec::Isolation::Databases.schema_only = true
      [seen, refusal { runs(1, see) { nil } }, rows_of(root, 'frs_elsewhere')]
    end

    assert_equal(['precious'], left)
    assert_match(/must be owner of \w+ notes\), so it takes a role that owns them, or a schema file/, message)
    databases, *found = seen.flatten(1).transpose

    assert_equal([4, [0] * 4, ['O'] * 4], [databases.uniq.size, *found])
  end

  # To turn a trigger off is something that others may listen for, and they are no less able to write elsewhere.
  def test_an_event_trigger_that_would_hear_of_it
    seen, message, left = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_events_test')
      config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      elsewhere(config)
      forget_orders_with('users')
      execute('CREATE FUNCTION forget_too() RETURNS event_trigger LANGUAGE plpgsql AS ' \
              '$$ BEGIN DELETE FROM public.orders; END $$',
              'CREATE EVENT TRIGGER hears ON ddl_command_end EXECUTE PROCEDURE forget_too()')
      seen = runs(2, -> { [value(DATABASE), User.count] }) { User.create! }
      FastRspec::Isolation::Databases.schema_only = true
      [seen, refusal { runs(1, -> {}) { nil } }, rows_of(config, 'frs_elsewhere')]
    end

    assert_equal(['precious'], left)
    assert_equal([[0] * 4, 4], [seen.flatten(1).map(&:last), seen.flatten(1).map(&:first).uniq.size])
    assert_match(/\(hears, an event trigger, would go off\), so it takes a schema file/, message)
  end

  # The connection goes on, and with it whoever has it.
  def test_an_error_while_a_clone_is_emptied_leaves_all_as_it_was
    found = in_project do
      template('postgres', 'frs_failing_test')
      elsewhere(ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys)
      forget_orders_with('users')
      User.create!
      tables = { 'public.users' => 'ONLY public.users', 'public.nowhere' => 'public.nowhere' }
      message = refusal { engine.__send__(:truncate, session, tables) }
      [message, User.count, value('SELECT tgenabled FROM pg_trigger'), ActiveRecord::Base.connection.active?]
    end

    assert_match(/relation "public.nowhere" does not exist/, found.first)
    assert_equal([1, 'O', true], found.drop(1))
  end
end
