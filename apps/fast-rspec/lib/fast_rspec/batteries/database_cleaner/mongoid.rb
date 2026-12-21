# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/core'
require 'fast_rspec/batteries/database_cleaner/mongoid/version'
require 'fast_rspec/batteries/database_cleaner/mongoid/deletion'

DatabaseCleaner[:mongoid].default_strategy = :deletion
