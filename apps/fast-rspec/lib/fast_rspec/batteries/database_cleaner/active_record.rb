# frozen_string_literal: true

require 'active_record'
require 'fast_rspec/batteries/database_cleaner/core'
require 'fast_rspec/batteries/database_cleaner/active_record/version'

ActiveSupport.on_load(:active_record) do
  require 'fast_rspec/batteries/database_cleaner/active_record/transaction'
  require 'fast_rspec/batteries/database_cleaner/active_record/truncation'
  require 'fast_rspec/batteries/database_cleaner/active_record/deletion'

  DatabaseCleaner[:active_record].default_strategy = :transaction
end
