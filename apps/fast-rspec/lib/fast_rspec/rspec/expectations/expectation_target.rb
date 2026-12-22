# frozen_string_literal: true

module RSpec
  module Expectations
    # What `expect(...)` returns.
    class ExpectationTarget
      UndefinedValue = Module.new

      # Kept separate so that minitest's expectation objects can borrow them.
      module InstanceMethods
        def to(matcher = nil, message = nil, &)
          prevent_operator_matchers(:to) unless matcher
          PositiveExpectationHandler.handle_matcher(target, matcher, message, &)
        end

        def not_to(matcher = nil, message = nil, &)
          prevent_operator_matchers(:not_to) unless matcher
          NegativeExpectationHandler.handle_matcher(target, matcher, message, &)
        end
        alias to_not not_to

        private

        def prevent_operator_matchers(verb)
          raise ArgumentError, 'The expect syntax does not support operator matchers, ' \
                               "so you must pass a matcher to `##{verb}`."
        end
      end

      include InstanceMethods

      attr_reader :target

      def self.for(value, block)
        if UndefinedValue.equal?(value)
          raise ArgumentError, 'You must pass either an argument or a block to `expect`.' unless block

          BlockExpectationTarget.new(block)
        elsif block
          raise ArgumentError, 'You cannot pass both an argument and a block to `expect`.'
        else
          ValueExpectationTarget.new(value)
        end
      end

      def initialize(value)
        @target = value
      end
    end

    # Used by nearly every expectation, so goes straight to the handler.
    class ValueExpectationTarget < ExpectationTarget
      def to(matcher = nil, message = nil, &)
        return super unless matcher

        enforce_value_expectation(matcher)
        PositiveExpectationHandler.handle_matcher(@target, matcher, message, &)
      end

      def not_to(matcher = nil, message = nil, &)
        return super unless matcher

        enforce_value_expectation(matcher)
        NegativeExpectationHandler.handle_matcher(@target, matcher, message, &)
      end

      private

      def enforce_value_expectation(matcher)
        return if Matchers::BuiltIn::BaseMatcher === matcher && matcher.supports_value_expectations?
        return if !matcher.respond_to?(:supports_value_expectations?) || matcher.supports_value_expectations?

        shown = Support::ObjectFormatter.format(matcher)
        RSpec.deprecate(
          "expect(value).to #{shown}",
          message: 'The implicit block expectation syntax is deprecated, you should pass ' \
                   'a block rather than an argument to `expect` to use the provided ' \
                   'block expectation matcher or the matcher must implement ' \
                   "`supports_value_expectations?`. e.g  `expect { value }.to #{shown}` not " \
                   "`expect(value).to #{shown}`"
        )
      end
    end

    class BlockExpectationTarget < ExpectationTarget
      def to(matcher, message = nil, &)
        enforce_block_expectation(matcher)
        super
      end

      def not_to(matcher, message = nil, &)
        enforce_block_expectation(matcher)
        super
      end
      alias to_not not_to

      private

      def enforce_block_expectation(matcher)
        return if matcher.respond_to?(:supports_block_expectations?) && matcher.supports_block_expectations?

        raise ExpectationNotMetError,
              'You must pass an argument rather than a block to `expect` to use the provided ' \
              "matcher (#{Support::ObjectFormatter.format(matcher)}), or the matcher must implement " \
              '`supports_block_expectations?`.'
      end
    end
  end
end
