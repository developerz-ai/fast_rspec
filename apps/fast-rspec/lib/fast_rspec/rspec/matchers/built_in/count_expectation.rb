# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # `once`, `exactly(3).times`, `at_least(2)`, … for matchers that count something.
      module CountExpectation
        WORDS = { once: 1, twice: 2, thrice: 3 }.freeze
        private_constant :WORDS

        def once = exactly(1)
        def twice = exactly(2)
        def thrice = exactly(3)
        def exactly(number) = constrain(:==, number)
        def at_most(number) = constrain(:<=, number)
        def at_least(number) = constrain(:>=, number)
        def times = self

        protected

        attr_reader :count_expectation_type, :expected_count

        private

        def has_expected_count? = !count_expectation_type.nil?

        def expected_count_matches?(actual_count)
          @actual_count = actual_count
          case count_expectation_type
          when nil then actual_count.positive?
          when :<=> then expected_count.cover?(actual_count)
          else actual_count.__send__(count_expectation_type, expected_count)
          end
        end

        # An `at_least` and an `at_most` make a range, held as type :<=>.
        def constrain(type, number)
          current = count_expectation_type
          raise_repeated_constraint if [:==, :<=>, type].include?(current)

          count = to_count(number)
          type, count = range_with(type, count) if current && type != :==
          @count_expectation_type = type
          @expected_count = count
          self
        end

        def range_with(type, count)
          min, max = type == :>= ? [count, expected_count] : [expected_count, count]
          raise ArgumentError, "The constraint at_least(#{min}).at_most(#{max}) is not possible" if min > max

          [:<=>, min..max]
        end

        def raise_repeated_constraint
          text = { :<= => 'at_least', :>= => 'at_most', :<=> => 'at_least/at_most combination' }
          raise ArgumentError, "Multiple #{text.fetch(count_expectation_type, 'count')} constraints are not supported"
        end

        def to_count(number)
          return number if number.is_a?(Numeric)

          WORDS.fetch(number) do
            raise ArgumentError, "Expected a number, :once, :twice or :thrice, but got #{number}"
          end
        end

        def count_expectation_description
          type = { :<= => ' at most', :>= => ' at least', :<=> => ' between' }[count_expectation_type]
          "#{type}#{human_readable_count(expected_count)}"
        end

        def count_failure_reason(action)
          "#{count_expectation_description} but #{action}#{human_readable_count(@actual_count)}"
        end

        def human_readable_count(count)
          case count
          when Range then " #{count.begin} and #{count.end} times"
          when nil then ''
          when 1 then ' once'
          when 2 then ' twice'
          else " #{count} times"
          end
        end
      end
    end
  end
end
