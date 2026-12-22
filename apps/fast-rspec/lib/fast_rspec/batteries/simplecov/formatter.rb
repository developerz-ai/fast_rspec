# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module Formatter
    # The formatters used when none is configured. Code Climate's reporter reads the JSON one.
    def self.from_env(env)
      env['CC_TEST_REPORTER_ID'] ? [HTMLFormatter, JSONFormatter] : [HTMLFormatter]
    end
  end
end
