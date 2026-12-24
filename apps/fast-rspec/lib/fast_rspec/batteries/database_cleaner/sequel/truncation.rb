# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/sequel/base'
require 'fast_rspec/batteries/database_cleaner/table_usage'

module DatabaseCleaner
  module Sequel
    class Truncation < Base
      MIGRATION_TABLES = %w[schema_info schema_migrations].freeze

      def initialize(options = {}) # rubocop:disable Lint/MissingSuper -- super rejects every option
        @only = options[:only] || []
        @except = options[:except] || []
        @pre_count = options[:pre_count] || false
      end

      def start
        @transaction_id = current_transaction_id
      end

      def clean
        return unless dirty?

        tables = tables_to_clean
        tables = tables_with_rows(tables) if @pre_count == true
        empty_tables(tables)
      end

      private

      def empty_tables(tables)
        tables = used_tables(tables)
        return truncate_together(tables) if db.database_type == :postgres

        tables.each do |table|
          db[table.to_sym].truncate
          reset_sqlite_ids(table) if db.database_type == :sqlite
        end
      end

      # In one statement, so tables that reference each other need no CASCADE, which would
      # also empty tables nobody asked for.
      def truncate_together(tables)
        return if tables.empty?

        db.run("TRUNCATE TABLE #{tables.map { |table| quoted(table) }.join(',')} RESTART IDENTITY;")
      end

      # Quoted even where the connection is set not to.
      def quoted(table) = %("#{table.to_s.gsub('"', '""')}")

      def reset_sqlite_ids(table)
        db[:sqlite_sequence].where(name: table).delete if db.table_exists?(:sqlite_sequence)
      end

      # Tables that hold rows, or are empty but have had their ids move on.
      def used_tables(tables)
        return tables if tables.empty?

        case db.database_type
        when :postgres then tables_in_plan(tables)
        when :mysql then tables & (tables_with_rows(tables) + mysql_used_ids)
        when :sqlite then delete_triggers? ? tables : tables & (tables_with_rows(tables) + sqlite_used_ids)
        else tables
        end
      end

      # Whether a DELETE may write to other tables. One that was empty before then has to be emptied, too.
      # SQLite's truncation is one. On PostgreSQL triggers are off meanwhile.
      def delete_triggers?
        case db.database_type
        when :sqlite then !db.fetch(TableUsage::SQLITE_HAS_TRIGGERS).empty?
        when :mysql then !db.fetch(TableUsage::MYSQL_HAS_DELETE_TRIGGERS).empty?
        else false
        end
      end

      def tables_with_rows(tables)
        tables.each_slice(TableUsage::UNION_LIMIT).flat_map do |slice|
          query = TableUsage.rows_query(slice) { |table| [db.literal(table), db.literal(::Sequel.identifier(table))] }
          db.fetch(query).map(:name)
        end
      end

      def tables_in_plan(tables)
        list = TableUsage.postgresql_list(tables.map { |table| quoted(table) }) { |name| db.literal(name) }
        names = db.fetch(format(TableUsage::POSTGRESQL_TRUNCATION_PLAN, tables: list)).map(:name)
        tables.select { |table| names.include?(quoted(table)) }
      end

      def mysql_used_ids
        db.synchronize do |connection|
          connection.query(TableUsage::MYSQL_FRESH_IDS) if !db.mariadb? && db.server_version >= 80_000
          db.fetch(TableUsage::MYSQL_USED_IDS).map { |row| row.values.first }
        end
      end

      def sqlite_used_ids
        db.fetch(TableUsage::SQLITE_HAS_IDS).empty? ? [] : db.fetch(TableUsage::SQLITE_USED_IDS).map(:name)
      end

      def dirty? = @transaction_id.nil? || @transaction_id != current_transaction_id

      # PostgreSQL's next transaction id: unchanged means nothing was written.
      def current_transaction_id
        return unless db.database_type == :postgres

        db.fetch('SELECT txid_snapshot_xmax(txid_current_snapshot()) AS txid').get(:txid)
      end

      def tables_to_clean
        tables = @only.any? ? @only : db.tables.map(&:to_s)
        # `only` may be symbols, which are none of the names to leave out: `only: [:schema_migrations]` empties
        # that table and `only: ['schema_migrations']` does not, as with database_cleaner-sequel 2.0.2.
        (tables - @except - MIGRATION_TABLES).map(&:to_s)
      end
    end
  end
end
