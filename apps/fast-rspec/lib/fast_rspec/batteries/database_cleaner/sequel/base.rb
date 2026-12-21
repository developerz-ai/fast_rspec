# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/strategy'

module DatabaseCleaner
  module Sequel
    class Base < DatabaseCleaner::Strategy
      # The only Sequel database there is, unless one was given.
      def db
        return @db if @db && @db != :default

        if ::Sequel::DATABASES.count > 1
          raise 'As you have more than one active sequel database you have to specify the one to use manually!'
        end

        ::Sequel::DATABASES.first || :default
      end
    end
  end
end
