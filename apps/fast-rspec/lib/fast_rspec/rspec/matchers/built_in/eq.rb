# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/equality'

module RSpec
  module Matchers
    module BuiltIn
      class Eq < Equality
        def description = "eq #{expected_formatted}"

        private

        def match(expected, actual) = actual == expected
        def comparison = '=='
      end
    end
  end
end
