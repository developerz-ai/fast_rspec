# frozen_string_literal: true

module RSpec
  module Expectations
    # Gives matchers written for RSpec 1 or 2 today's failure message methods.
    class LegacyMatcherAdapter < Matchers::MatcherDelegator
      def self.adapt(matcher) = RSpec2.wrap(matcher) || RSpec1.wrap(matcher) || matcher

      def self.wrap(matcher)
        new(matcher) if interface_matches?(matcher)
      end

      def initialize(matcher)
        super
        ::RSpec.warn_deprecation(<<~MESSAGE, type: 'legacy_matcher')
          #{matcher.class.name || matcher.inspect} implements a legacy RSpec matcher
          protocol. For the current protocol you should expose the failure messages
          via the `failure_message` and `failure_message_when_negated` methods.
          (Used from #{CallerFilter.first_non_rspec_line})
        MESSAGE
      end

      class RSpec2 < self
        def self.interface_matches?(matcher)
          { failure_message: :failure_message_for_should,
            failure_message_when_negated: :failure_message_for_should_not }.any? do |current, legacy|
            !matcher.respond_to?(current) && matcher.respond_to?(legacy)
          end
        end

        def failure_message = base_matcher.failure_message_for_should
        def failure_message_when_negated = base_matcher.failure_message_for_should_not
      end

      class RSpec1 < self
        def self.interface_matches?(matcher)
          !matcher.respond_to?(:failure_message_when_negated) && matcher.respond_to?(:negative_failure_message)
        end

        def failure_message = base_matcher.failure_message
        def failure_message_when_negated = base_matcher.negative_failure_message
      end
    end

    # RSpec 3.0 shipped with this typo, so it is API.
    LegacyMacherAdapter = LegacyMatcherAdapter
  end
end
