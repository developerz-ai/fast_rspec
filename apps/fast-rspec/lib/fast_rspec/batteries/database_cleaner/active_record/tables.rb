# frozen_string_literal: true

require 'delegate'
require 'fast_rspec/batteries/database_cleaner/table_usage'

module DatabaseCleaner
  module ActiveRecord
    # A connection plus what cleaning needs to know about its tables. One subclass per SQL dialect.
    # What is worth cleaning is looked up first:
    #   tables_with_rows   hold rows now
    #   pre_count_tables   were used: hold rows, or are empty but their ids have moved on
    class Tables < SimpleDelegator
      def self.for(connection)
        case connection.adapter_name
        when 'Mysql2', 'Trilogy' then MysqlTables
        when 'SQLite' then SQLiteTables
        when 'PostgreSQL', 'PostGIS' then PostgresqlTables
        else self
        end.new(connection)
      end

      def database_cleaner_view_cache = @database_cleaner_view_cache ||= views

      # Table lists are assumed not to change while the suite runs.
      def database_cleaner_table_cache = @database_cleaner_table_cache ||= database_tables

      def database_tables = tables

      def tables_with_rows(tables)
        tables.each_slice(TableUsage::UNION_LIMIT).flat_map { |slice| select_values(rows_query(slice)) }
      end

      def pre_count_tables(tables) = tables_with_rows(tables)

      # Whether a DELETE may write to other tables. One that was empty before then has to be emptied, too.
      def delete_triggers? = false

      def truncate_tables(tables, _options)
        used = delete_triggers? ? tables : pre_count_tables(tables)
        return if used.empty?

        disable_referential_integrity { used.each { |table| truncate_table(table) } }
      end

      def truncate_table(table) = execute("TRUNCATE TABLE #{quote_table_name(table)}")

      # Whether one unchanging query finds the tables with rows, however many tables there are.
      def stable_rows_query? = false

      # Yields with foreign keys unenforced for deletes from the given tables.
      def without_foreign_keys(_tables, &) = disable_referential_integrity(&)

      def reset_ids(_table) = raise("reset_id option not supported for #{adapter_name}")

      def rows_query(tables) = TableUsage.rows_query(tables) { |table| [quote(table), quote_table_name(table)] }
    end

    class MysqlTables < Tables
      def stable_rows_query? = true

      def pre_count_tables(tables) = tables & (tables_with_rows(tables) + tables_with_used_ids)

      def reset_ids(table) = execute("ALTER TABLE #{quote_table_name(table)} AUTO_INCREMENT = 1")

      private

      def tables_with_used_ids
        read_fresh_statistics
        select_values(TableUsage::MYSQL_USED_IDS)
      end

      def read_fresh_statistics
        return if @fresh_statistics.equal?(__getobj__)

        execute(TableUsage::MYSQL_FRESH_IDS) if !mariadb? && database_version >= '8.0'
        @fresh_statistics = __getobj__
      end
    end

    class SQLiteTables < Tables
      def pre_count_tables(tables)
        used = sequences? ? select_values(TableUsage::SQLITE_USED_IDS) : []
        tables & (used + tables_with_rows(tables))
      end

      def delete_triggers? = !select_value(TableUsage::SQLITE_HAS_TRIGGERS).nil?

      # SQLite has no TRUNCATE; its DELETE without WHERE is already optimised into one.
      def truncate_table(table)
        execute("DELETE FROM #{quote_table_name(table)}")
        reset_ids(table) if sequences?
      end

      def reset_ids(table) = execute("DELETE FROM sqlite_sequence WHERE name = #{quote(table)}")

      private

      def sequences? = !select_value(TableUsage::SQLITE_HAS_IDS).nil?
    end

    class PostgresqlTables < Tables
      # See TableUsage::POSTGRESQL_TRUNCATION_PLAN: the last two are totals.
      PlannedTable = Struct.new(:name, :used, :bytes, :guarded)
      # Up to here DELETE is the quicker of the two, by a factor that grows with the number of
      # tables that reference the ones in use.
      DELETE_BELOW = 1024 * 1024 # bytes

      # Active Record lists tables without their schema; this one covers the whole search path.
      def tables_with_schema
        select_values(<<~SQL)
          SELECT schemaname || '.' || tablename FROM pg_tables
          WHERE tablename !~ '_prt_' AND #{Base.exclusion_condition('tablename')}
            AND schemaname = ANY (current_schemas(false))
        SQL
      end

      def database_tables = tables_with_schema

      def tables_with_rows(tables) = super(pre_count_tables(tables))

      def pre_count_tables(tables)
        used = select_values(format(TableUsage::POSTGRESQL_USED, tables: list(tables)))
        tables.select { |table| used.include?(quote_table_name(table)) }
      end

      def truncate_tables(tables, options)
        return if tables.empty?

        rows = select_rows(format(TableUsage::POSTGRESQL_TRUNCATION_PLAN, tables: list(tables)))
        plan = rows.map { |row| PlannedTable.new(*row) }
        return if plan.empty?
        return delete_together(plan.select(&:used).map(&:name)) if deletable?(plan)

        names = plan.filter_map(&:name)
        truncate = -> { execute("TRUNCATE TABLE #{names.join(', ')} RESTART IDENTITY #{options[:truncate_option]}") }
        # A trigger may refuse it, on a table that is only to be added to.
        plan.first.guarded ? without_foreign_keys(names, &truncate) : truncate.call
      end

      # Active Record's version locks and alters every table of the database. In a transaction, so
      # that no failure leaves triggers disabled.
      def without_foreign_keys(tables)
        transaction(requires_new: true) do
          disabled = disable_triggers(tables)
          yield
          toggle_triggers(tables, 'ENABLE') if disabled
        end
      end

      def delete_triggers? = !select_value(TableUsage::POSTGRESQL_RUNS_TRIGGERS).nil?

      def reset_ids(table) = reset_pk_sequence!(table)

      private

      def list(tables)
        TableUsage.postgresql_list(tables.map { |table| quote_table_name(table) }) { |name| quote(name) }
      end

      # A DELETE may do more or less than empty a guarded table, and resetting ids with setval
      # outlives a rollback. And when a table outside the list references one of these, it
      # is for TRUNCATE to refuse, or to cascade to it.
      def deletable?(plan)
        return false if transaction_open? || plan.first.guarded

        plan.first.bytes < DELETE_BELOW && plan.all?(&:name)
      end

      # As a single statement, whose foreign keys are only checked once all of it is done.
      def delete_together(names)
        deletes = names.each_with_index.map { |name, index| "deleted_#{index} AS (DELETE FROM #{name})" }
        execute(<<~SQL)
          WITH #{deletes.join(', ')} SELECT 1;
          SELECT setval(seqrelid::regclass, seqstart, false)
          FROM pg_sequence JOIN pg_depend ON objid = seqrelid AND classid = 'pg_class'::regclass
          WHERE deptype IN ('a', 'i') AND refobjid IN (#{names.map { |name| "#{quote(name)}::regclass" }.join(', ')})
        SQL
      end

      # Only a superuser may, and nobody while a deferred foreign key waits for the end of the transaction. All
      # that is left then is to hope for a harmless order, as with Active Record.
      def disable_triggers(tables)
        transaction(requires_new: true) { toggle_triggers(tables, 'DISABLE') }
        true
      rescue ::ActiveRecord::StatementInvalid => e
        raise unless e.message.match?(/permission denied|InsufficientPrivilege|pending trigger events|ObjectInUse/)

        false
      end

      def toggle_triggers(tables, action)
        execute(tables.map { |table| "ALTER TABLE #{quote_table_name(table)} #{action} TRIGGER ALL" }.join('; '))
      end
    end

    private_constant :Tables, :MysqlTables, :SQLiteTables, :PostgresqlTables
  end
end
