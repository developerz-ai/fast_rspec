# frozen_string_literal: true

require 'test/unit/assertions'

module RSpec
  module Core
    # Makes Test::Unit's assertions available in examples, for `config.expect_with :test_unit`.
    module TestUnitAssertionsAdapter
      include ::Test::Unit::Assertions

      # Some versions of Test::Unit are a layer over Minitest, which needs its own adapter.
      if defined?(::Minitest::Assertions) && self < ::Minitest::Assertions
        require 'fast_rspec/rspec/core/minitest_assertions_adapter'
        include MinitestAssertionsAdapter
      end
    end
  end
end
