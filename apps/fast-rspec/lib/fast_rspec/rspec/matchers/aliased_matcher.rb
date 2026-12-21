# frozen_string_literal: true

module RSpec
  module Matchers
    # A matcher under another name: same behavior, reworded messages.
    class AliasedMatcher < MatcherDelegator
      def initialize(base_matcher, description_block)
        @description_block = description_block
        super(base_matcher)
      end

      # Keeps the alias through chained calls such as `a_value_within(1).of(3)`.
      def method_missing(...) # rubocop:disable Style/MissingRespondToMissing
        result = super
        Matchers.is_a_matcher?(result) ? self.class.new(result, @description_block) : result
      end

      def description = @description_block.call(super)
      def failure_message = @description_block.call(super)
      def failure_message_when_negated = @description_block.call(super)
    end

    # For `a_value`, whose `==` and `===` build matchers rather than compare.
    class AliasedMatcherWithOperatorSupport < AliasedMatcher
      undef ==
      undef ===
    end

    # Matches when the original does not.
    class AliasedNegatedMatcher < AliasedMatcher
      def matches?(...)
        return !super unless @base_matcher.respond_to?(:does_not_match?)

        @base_matcher.does_not_match?(...)
      end

      def does_not_match?(...) = @base_matcher.matches?(...)

      def failure_message = best_message(:failure_message, :failure_message_when_negated)
      def failure_message_when_negated = best_message(:failure_message_when_negated, :failure_message)

      private

      # A default message reads best with the new name in it ("expected x to exclude y"). A
      # hand-written one, or one the alias did not change, is only true in its opposite form.
      def best_message(same, opposite)
        if BuiltIn::BaseMatcher::DefaultFailureMessages.has_default_failure_messages?(@base_matcher)
          message = @base_matcher.__send__(same)
          reworded = @description_block.call(message)
          return reworded if reworded != message
        end

        @base_matcher.__send__(opposite)
      end
    end
  end
end
