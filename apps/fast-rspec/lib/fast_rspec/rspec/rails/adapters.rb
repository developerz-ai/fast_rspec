# frozen_string_literal: true

# Rails' test helpers are written for Minitest::Test. These modules give an example group the
# parts of it they expect: assertions, lifecycle methods, `setup` and `teardown`.
require 'minitest'
require 'minitest/assertions'

module RSpec
  module Rails
    Assertions = ::Minitest::Assertions
  end
end

require_relative 'assertion_delegator'
require_relative 'minitest_assertion_adapter'
require_relative 'lifecycle_adapters'
