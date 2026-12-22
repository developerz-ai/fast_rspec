# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/strategy'

module DatabaseCleaner
  module Mongoid
    # Empties the collections of a Mongoid client; `db` names one from mongoid.yml.
    class Deletion < DatabaseCleaner::Strategy
      def initialize(only: [], except: []) # rubocop:disable Lint/MissingSuper -- super rejects every option
        @only = only
        @except = except
      end

      def clean
        names = @only.any? ? @only : client.database.collection_names
        (names - @except).each { |name| client[name].delete_many }
      end

      private

      def client = db == :default ? ::Mongoid::Clients.default : ::Mongoid::Clients.with_name(db)
    end
  end
end
