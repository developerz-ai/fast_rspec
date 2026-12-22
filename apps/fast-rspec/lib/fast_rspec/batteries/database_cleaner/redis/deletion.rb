# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/strategy'

module DatabaseCleaner
  module Redis
    # Deletes keys. `db` is a URL, a ::Redis, or the default server.
    class Deletion < DatabaseCleaner::Strategy
      def initialize(only: [], except: []) # rubocop:disable Lint/MissingSuper -- super rejects every option
        @only = only
        @except = except
      end

      def initialize_copy(source)
        super
        @connection = nil
      end

      def clean
        if @only.empty? && @except.empty?
          connection.flushdb
        else
          keys = matching_keys
          connection.del(*keys) unless keys.empty?
        end
        connection.quit unless db == :default
      end

      private

      def matching_keys = (@only.empty? ? connection.keys : expand(@only)) - expand(@except)

      def expand(patterns) = patterns.flat_map { |pattern| connection.keys(pattern) }

      def connection
        @connection ||=
          if db == :default then ::Redis.new
          elsif db.is_a?(::Redis) then db
          else ::Redis.new(url: db)
          end
      end
    end
  end
end
