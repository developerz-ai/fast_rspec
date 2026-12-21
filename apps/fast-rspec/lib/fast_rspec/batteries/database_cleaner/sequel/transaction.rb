# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/sequel/base'

module DatabaseCleaner
  module Sequel
    # Sequel only offers block transactions; a suspended fiber holds one open between `start`
    # and `clean`.
    class Transaction < Base
      def start
        database = db
        fiber = Fiber.new do
          database.transaction(rollback: :always, savepoint: true, auto_savepoint: true) { Fiber.yield }
        end
        fiber.resume
        open_transactions << fiber
      end

      def clean = open_transactions.pop&.resume

      def initialize_copy(source)
        super
        @open_transactions = nil
      end

      private

      def open_transactions = @open_transactions ||= []
    end
  end
end
