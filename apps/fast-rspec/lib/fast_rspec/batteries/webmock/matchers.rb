# frozen_string_literal: true

module WebMock
  module Matchers
    # Integration-specific matchers (`have_requested`, …) live in rspec_matchers.rb.

    class AnyArgMatcher
      def initialize(_ignored); end

      def ==(_other) = true

      def inspect = 'anything'
    end

    # A partial hash. Sits on the left of `==`, so it can stand in for any nested value.
    class HashArgumentMatcher
      # rspec-mocks' own `hash_including(...)` wins in specs; both kinds mean the same here.
      def self.from_rspec_matcher(matcher) = new(matcher.instance_variable_get(:@expected))

      def initialize(expected)
        @expected = Util::HashKeysStringifier.stringify_keys!(expected, deep: true).sort.to_h
      end

      private

      def matches_pair?(actual, key, expected)
        # rubocop:disable-next Style/CaseEquality -- Regexps and matchers too
        actual.key?(key) && expected === actual[key]
      end
    end

    class HashIncludingMatcher < HashArgumentMatcher
      def ==(other)
        other.respond_to?(:key?) && @expected.all? { |key, value| matches_pair?(other, key, value) }
      end

      def inspect = "hash_including(#{@expected.inspect})"
    end

    class HashExcludingMatcher < HashArgumentMatcher
      def ==(other)
        other.respond_to?(:key?) && @expected.none? { |key, value| matches_pair?(other, key, value) }
      end

      def inspect = "hash_excluding(#{@expected.inspect})"
    end
  end
end
