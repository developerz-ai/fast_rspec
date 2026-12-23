# frozen_string_literal: true

module WebMock
  module Matchers
    # Integration-specific matchers (`have_requested`, …) live in rspec_matchers.rb.

    class AnyArgMatcher
      def initialize(_ignored); end

      def ==(_other) = true
      alias === ==

      def inspect = 'anything'
    end

    # A partial hash. Sits on the left of `==`, so it can stand in for any nested value.
    class HashArgumentMatcher
      # rspec-mocks' own `hash_including(...)` wins in specs; both kinds mean the same here.
      def self.from_rspec_matcher(matcher) = new(matcher.instance_variable_get(:@expected))

      # `declared` still tells `:x_token` from "x_token", which are two different headers.
      attr_reader :declared, :expected

      def initialize(expected)
        @declared = expected
        @expected = Util::HashKeysStringifier.stringify_keys!(expected, deep: true).sort.to_h
      end

      # Nothing expected is met by anything, a request without a query included.
      def ==(other) = matches_everything? || (other.respond_to?(:key?) && matches_pairs?(other))
      alias === ==

      def matches_everything? = @expected.empty?

      private

      def matches_pair?(actual, key, expected)
        # rubocop:disable-next Style/CaseEquality -- Regexps and matchers too
        actual.key?(key) && expected === actual[key]
      end
    end

    class HashIncludingMatcher < HashArgumentMatcher
      def inspect = "hash_including(#{@expected.inspect})"

      private

      def matches_pairs?(actual) = @expected.all? { |key, value| matches_pair?(actual, key, value) }
    end

    class HashExcludingMatcher < HashArgumentMatcher
      def inspect = "hash_excluding(#{@expected.inspect})"

      private

      def matches_pairs?(actual) = @expected.none? { |key, value| matches_pair?(actual, key, value) }
    end
  end
end
