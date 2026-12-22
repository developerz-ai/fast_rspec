# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class Cover < BaseMatcher
        def initialize(*expected)
          super(expected)
        end

        def matches?(range)
          @actual = range
          expected.all? { |value| range.cover?(value) }
        end

        def does_not_match?(range)
          @actual = range
          expected.none? { |value| range.cover?(value) }
        end
      end
    end
  end
end
