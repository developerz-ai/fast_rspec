# frozen_string_literal: true

module RSpec
  module Expectations
    # What the positive and the negative handler do alike.
    module ExpectationHelper
      def self.check_message(message)
        return if message.nil? || message.respond_to?(:to_str) || message.respond_to?(:call)

        RSpec.warning('ignoring the provided expectation message argument' \
                      "(#{message.inspect}) since it is not a string or a proc")
      end

      # `have_received` answers with the message expectation, which fails later, on its own.
      def self.pass_message_on(result, message)
        result.error_generator.opts[:message] = message if result.respond_to?(:error_generator)
      end

      def self.handle_failure(matcher, message, failure_message_method)
        message = message.call if message.respond_to?(:call)
        message ||= matcher.__send__(failure_message_method)

        if matcher.respond_to?(:diffable?) && matcher.diffable?
          Expectations.fail_with(message, matcher.expected, matcher.actual)
        else
          Expectations.fail_with(message)
        end
      end
    end

    class PositiveExpectationHandler
      class << self
        def handle_matcher(actual, initial_matcher, custom_message = nil, &)
          ExpectationHelper.check_message(custom_message) if custom_message
          matcher = initial_matcher
          matcher = LegacyMatcherAdapter.adapt(matcher) unless Matchers::BuiltIn::BaseMatcher === matcher
          return Matchers::BuiltIn::PositiveOperatorMatcher.new(actual) unless initial_matcher

          result = matcher.matches?(actual, &)
          ExpectationHelper.pass_message_on(result, custom_message) if custom_message
          result || ExpectationHelper.handle_failure(matcher, custom_message, :failure_message)
        ensure
          # Whatever happened: one-liner examples are named after their last expectation.
          Matchers.remember_expectation(self, matcher)
        end

        def verb = 'is expected to'
        def should_method = :should
        def opposite_should_method = :should_not
      end
    end

    class NegativeExpectationHandler
      class << self
        def handle_matcher(actual, initial_matcher, custom_message = nil, &)
          ExpectationHelper.check_message(custom_message) if custom_message
          matcher = initial_matcher
          matcher = LegacyMatcherAdapter.adapt(matcher) unless Matchers::BuiltIn::BaseMatcher === matcher
          return Matchers::BuiltIn::NegativeOperatorMatcher.new(actual) unless initial_matcher

          result = does_not_match?(matcher, actual, &)
          ExpectationHelper.pass_message_on(result, custom_message) if custom_message
          result || ExpectationHelper.handle_failure(matcher, custom_message, :failure_message_when_negated)
        ensure
          # Whatever happened: one-liner examples are named after their last expectation.
          Matchers.remember_expectation(self, matcher)
        end

        def does_not_match?(matcher, actual, &)
          return matcher.does_not_match?(actual, &) if matcher.respond_to?(:does_not_match?)

          !matcher.matches?(actual, &)
        end

        def verb = 'is expected not to'
        def should_method = :should_not
        def opposite_should_method = :should
      end
    end
  end
end
