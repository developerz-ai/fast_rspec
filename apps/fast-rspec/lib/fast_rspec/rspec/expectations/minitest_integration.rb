# frozen_string_literal: true

require 'fast_rspec/rspec/expectations'

Minitest::Test.class_eval do
  include RSpec::Matchers

  def expect(*, &)
    self.assertions += 1
    super
  end

  # minitest reports its own assertion class as a failure and everything else as an error.
  def aggregate_failures(*, &)
    super
  rescue RSpec::Expectations::MultipleExpectationsNotMetError => e
    raise Minitest::Assertion, e.message, e.backtrace
  end
end

# Defined by minitest/spec, whose `expect` then takes precedence over ours.
if defined?(Minitest::Expectation)
  Minitest::Expectation.class_eval do
    include RSpec::Expectations::ExpectationTarget::InstanceMethods

    %i[to not_to to_not].each do |name|
      define_method(name) do |*args, &block|
        ctx.assertions += 1
        super(*args, &block)
      end
    end
  end
end

module RSpec
  module Expectations
    remove_const :ExpectationNotMetError
    ExpectationNotMetError = Minitest::Assertion
  end
end
