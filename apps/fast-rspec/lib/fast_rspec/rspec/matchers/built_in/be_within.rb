# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class BeWithin < BaseMatcher
        def initialize(delta)
          super()
          @delta = delta
        end

        def of(expected)
          @expected = expected
          @tolerance = @delta
          @unit = ''
          self
        end

        def percent_of(expected)
          @expected = expected
          @tolerance = expected.abs * @delta / 100.0
          @unit = '%'
          self
        end

        def matches?(actual)
          @actual = actual
          unless defined?(@expected)
            raise ArgumentError, "You must set an expected value using #of: be_within(#{@delta}).of(expected_value)"
          end

          numeric? && (actual - expected).abs <= @tolerance
        end

        def failure_message
          "expected #{actual_formatted} to #{description}" \
            "#{', but it could not be treated as a numeric value' unless numeric?}"
        end

        def failure_message_when_negated = "expected #{actual_formatted} not to #{description}"

        def description = "be within #{@delta}#{@unit} of #{expected_formatted}"

        private

        def numeric? = @actual.respond_to?(:-)
      end
    end
  end
end
