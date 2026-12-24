# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/active_record/truncation'

module DatabaseCleaner
  module ActiveRecord
    # Empties tables with DELETE: quicker than TRUNCATE when they hold few rows. Ids carry on
    # from where they were unless `reset_ids` is set.
    class Deletion < Truncation
      private

      def empty_tables(tables)
        tables = connection.pre_count_tables(tables) if @pre_count == true
        return if tables.empty?

        connection.without_foreign_keys(tables) do
          tables.each do |table|
            delete_table(connection, table)
            connection.reset_ids(table) if @reset_ids
          end
        end
      end

      def delete_table(connection, table)
        connection.execute("DELETE FROM #{connection.quote_table_name(table)} WHERE 1=1")
      end

      def candidate_tables(connection)
        return super if connection.delete_triggers?
        return connection.pre_count_tables(super) if @reset_ids
        return connection.tables_with_rows(super) unless connection.stable_rows_query?

        query = table_stats_query(connection)
        query.empty? ? [] : connection.select_values(query)
      end

      # Worth keeping: it only depends on the list of tables, which is assumed not to change.
      def table_stats_query(connection)
        return build_table_stats_query(connection) unless @cache_tables

        @table_stats_query ||= build_table_stats_query(connection)
      end

      def build_table_stats_query(connection)
        connection.rows_query(connection.database_tables - migration_storage_names)
      end
    end
  end
end
