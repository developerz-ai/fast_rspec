# frozen_string_literal: true

module RSpec
  module Support
    # How composed matchers compare: `==`, then `===`, applied inside arrays and hash values.
    module FuzzyMatcher
      class << self
        def values_match?(expected, actual)
          if Hash === actual
            return hashes_match?(expected, actual) if Hash === expected
          elsif Range === expected
            return expected == actual
          elsif Array === expected && Enumerable === actual && !(Struct === actual)
            return arrays_match?(expected, actual.to_a)
          end
          return true if expected == actual # which may be an object that `!` makes another one of, not true

          case_equal?(expected, actual)
        end

        private

        # A lambda's `===` calls it, which raises when the arity does not fit.
        def case_equal?(expected, actual)
          expected === actual # rubocop:disable Style/CaseEquality -- what matching means
        rescue ArgumentError
          false
        end

        def arrays_match?(expected, actual)
          return false unless expected.size == actual.size

          expected.each_with_index { |item, index| return false unless values_match?(item, actual[index]) }
          true
        end

        def hashes_match?(expected, actual)
          return false unless expected.size == actual.size

          expected.all? { |key, value| values_match?(value, actual.fetch(key) { return false }) }
        end
      end
    end
  end
end
