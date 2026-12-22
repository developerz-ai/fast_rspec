# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/core'
require 'fast_rspec/batteries/database_cleaner/sequel/version'
require 'fast_rspec/batteries/database_cleaner/sequel/transaction'
require 'fast_rspec/batteries/database_cleaner/sequel/truncation'
require 'fast_rspec/batteries/database_cleaner/sequel/deletion'

DatabaseCleaner[:sequel].default_strategy = :transaction
