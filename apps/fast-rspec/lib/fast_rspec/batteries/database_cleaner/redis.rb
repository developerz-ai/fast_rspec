# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/core'
require 'fast_rspec/batteries/database_cleaner/redis/version'
require 'fast_rspec/batteries/database_cleaner/redis/deletion'

DatabaseCleaner[:redis].default_strategy = :deletion
