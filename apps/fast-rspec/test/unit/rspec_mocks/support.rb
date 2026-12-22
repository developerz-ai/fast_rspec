# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/mocks'

# `should_receive` and `stub` on every object would show in other tests of this process.
RSpec::Mocks.configuration.syntax = :expect

module RSpecMocksSupport
  class Example
    include RSpec::Mocks::ExampleMethods
  end

  private

  # Runs the block as an example; returns the message it failed with, if any. Mock failures are
  # no StandardErrors, so the harness would not catch them.
  def failure(&)
    RSpec::Mocks.with_temporary_scope { Example.new.instance_exec(&) }
    nil
  rescue RSpec::Mocks::MockExpectationError => e
    e.message
  end

  def assert_passes(&) = assert_nil(failure(&))
  def assert_fails(message, &) = assert_equal(message, failure(&))
end
