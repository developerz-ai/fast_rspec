# frozen_string_literal: true

require 'fast_rspec/rspec/mocks'

module RSpec
  module Mocks
    module MinitestIntegration
      include ExampleMethods

      def before_setup
        Mocks.setup
        super
      end

      def after_teardown
        super
        # A test that already failed has said what matters.
        Mocks.verify unless failures.any?
      ensure
        Mocks.teardown
      end
    end
  end
end

Minitest::Test.include(RSpec::Mocks::MinitestIntegration)

# Defined by minitest/spec, whose `expect` then takes precedence over ours. rspec-expectations'
# integration, when loaded first, already understands our matchers.
if defined?(Minitest::Expectation) &&
   !(defined?(RSpec::Expectations) && Minitest::Expectation.method_defined?(:to))
  Minitest::Expectation.class_eval do
    include RSpec::Mocks::ExpectationTargetMethods

    %i[to not_to to_not].each do |name|
      define_method(name) do |*args, &block|
        ctx.assertions += 1
        super(*args, &block)
      end
    end
  end
end

# Reported as a failure rather than an error.
RSpec::Mocks.__send__(:remove_const, :MockExpectationError)
RSpec::Mocks::MockExpectationError = Minitest::Assertion
