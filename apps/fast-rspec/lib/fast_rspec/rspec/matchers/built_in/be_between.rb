# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class BeBetween < BaseMatcher
        def initialize(min, max)
          super()
          @min = min
          @max = max
          inclusive
        end

        def inclusive = compare_with(:>=, :<=, :inclusive)
        def exclusive = compare_with(:>, :<, :exclusive)

        def matches?(actual)
          @actual = actual
          comparable? && actual.__send__(@lower, @min) && actual.__send__(@upper, @max)
        rescue ArgumentError
          false
        end

        def failure_message
          return super if comparable?

          "#{super}, but it does not respond to `#{@upper}` and `#{@lower}`"
        end

        def description = "be between #{description_of(@min)} and #{description_of(@max)} (#{@mode})"

        private

        def compare_with(lower, upper, mode)
          @lower = lower
          @upper = upper
          @mode = mode
          self
        end

        def comparable? = @actual.respond_to?(@upper) && @actual.respond_to?(@lower)
      end
    end
  end
end
