# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class Match < BaseMatcher
        def initialize(expected)
          super
          @expected_captures = nil
        end

        def with_captures(*captures)
          @expected_captures = captures
          self
        end

        def description
          text = "match #{surface_descriptions_in(expected).inspect}"
          return text unless @expected_captures && expected.match(actual)

          "#{text} with captures #{surface_descriptions_in(@expected_captures).inspect}"
        end

        def failure_message
          return super if !(Array === expected) || actual.respond_to?(:to_a) || actual.respond_to?(:to_ary)

          'expected a collection that can be converted to an array with ' \
            "`#to_ary` or `#to_a`, but got #{actual_formatted}"
        end

        def diffable? = true

        private

        def match(expected, actual)
          return captures_match?(actual.match(expected)) if @expected_captures
          return true if values_match?(expected, actual)

          !(Array === expected) && can_ask_actual?(expected, actual) && actual.match(expected)
        end

        # String#match and Regexp#match raise when given a matcher.
        def can_ask_actual?(expected, actual)
          actual.respond_to?(:match) &&
            !(Matchers.is_a_matcher?(expected) && (String === actual || Regexp === actual))
        end

        def captures_match?(match_data)
          return false unless match_data

          named = match_data.named_captures
          matched_by_name = named.any? && [named, named.transform_keys(&:to_sym)].any? do |captures|
            values_match?(@expected_captures.last, captures)
          end
          matched_by_name || values_match?(@expected_captures, match_data.captures)
        end
      end
    end
  end
end
