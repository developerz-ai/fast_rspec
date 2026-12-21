# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/core'
require 'fast_rspec/batteries/database_cleaner/mongo/version'
require 'fast_rspec/batteries/database_cleaner/mongo/deletion'

DatabaseCleaner[:mongo].default_strategy = :deletion
