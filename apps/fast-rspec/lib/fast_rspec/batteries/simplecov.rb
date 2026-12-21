# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

# Code coverage under upstream's API: configuration, lifecycle and reports of simplecov 0.22,
# plus one merged result for every worker of our parallel runner.
module SimpleCov
  extend Configuration
  extend Lifecycle
  extend Reporting
end

require 'fast_rspec/batteries/simplecov/defaults' unless ENV['SIMPLECOV_NO_DEFAULTS']
