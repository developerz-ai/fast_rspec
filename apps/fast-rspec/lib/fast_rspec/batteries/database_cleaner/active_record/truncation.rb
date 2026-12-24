# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/active_record/base'
require 'fast_rspec/batteries/database_cleaner/active_record/tables'

module DatabaseCleaner
  module ActiveRecord
    # Empties tables with TRUNCATE, resetting their id sequences.
    class Truncation < Base
      OPTIONS = %i[only except pre_count cache_tables reset_ids truncate_option].freeze

      def initialize(options = {}) # rubocop:disable Lint/MissingSuper -- super rejects every option
        unless (options.keys - OPTIONS).empty?
          raise ArgumentError, "The only valid options are #{OPTIONS.map(&:inspect).join(', ')}. " \
                               "You specified #{options.keys.join(',')}."
        end

        @only = Array(options[:only]).map(&:to_s)
        @except = Array(options[:except]).map(&:to_s)
        @pre_count = options[:pre_count]
        @cache_tables = options.fetch(:cache_tables, true)
        @reset_ids = options[:reset_ids]
        @truncate_option = options[:truncate_option] || :restrict
      end

      def initialize_copy(source)
        super
        @connection = nil
      end

      def clean
        refresh_connection
        empty_tables(tables_to_clean(connection))
        release_connection
      end

      private

      def connection = @connection ||= Tables.for(lease_connection)

      # The connection went back to the pool after the last clean; this may be another one.
      def refresh_connection = connection.__setobj__(lease_connection)

      # It leaves out unused tables with and without `pre_count`, but has to know of all: PostgreSQL wants
      # those that reference a used one to be named as well.
      def empty_tables(tables)
        connection.truncate_tables(tables, { truncate_option: @truncate_option })
      end

      def tables_to_clean(connection)
        tables = @only.any? ? @only : candidate_tables(connection)
        tables - @except - connection.database_cleaner_view_cache - migration_storage_names
      end

      def candidate_tables(connection)
        tables = @cache_tables ? connection.database_cleaner_table_cache : connection.database_tables
        tables.map { |table| table.split('.').last }
      end

      def migration_storage_names
        [self.class.migration_table_name, ::ActiveRecord::Base.internal_metadata_table_name]
      end
    end
  end
end
