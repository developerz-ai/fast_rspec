# frozen_string_literal: true

require 'mongo'
require 'fast_rspec/batteries/database_cleaner/strategy'
require 'fast_rspec/batteries/database_cleaner/deprecation'

module DatabaseCleaner
  module Mongo
    # Empties the collections of a Mongo::Database.
    class Deletion < DatabaseCleaner::Strategy
      def initialize(only: [], except: [], cache_tables: nil) # rubocop:disable Lint/MissingSuper -- super rejects every option
        @only = only
        @except = except
        return if cache_tables.nil?

        DatabaseCleaner.deprecate "The mongo adapter's :cache_tables option has no effect, " \
                                  'and will be removed in database_cleaner-mongo 3.0.'
      end

      def db = @db || raise('You have not specified a database.  (see Mongo::Database)')

      def clean = collections_to_clean.each(&:delete_many)

      private

      def collections_to_clean
        db.collections.select do |collection|
          name = collection.name
          !name.start_with?('system.') && (@only.empty? || @only.include?(name)) && !@except.include?(name)
        end
      end
    end
  end
end
