# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/active_record/base'

module DatabaseCleaner
  module ActiveRecord
    # Runs the test in a transaction that is never committed.
    class Transaction < Base
      def start
        connection = lease_connection
        # A lazily connecting adapter configures its session now, not inside our transaction.
        connection.transaction { nil }
        # Not joinable, so the test's own transactions become savepoints of ours.
        connection.begin_transaction(joinable: false)
      end

      # Code under test may have opened transactions on other connections of the pool.
      def clean
        connection_class.connection_pool.connections.each do |connection|
          connection.lock.synchronize do
            connection.rollback_transaction if connection.open_transactions.positive?
          end
        end
        release_connection
      end
    end
  end
end
