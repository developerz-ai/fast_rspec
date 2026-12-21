# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/equality'

module RSpec
  module Matchers
    module BuiltIn
      class Eql < Equality
        private

        def match(expected, actual) = actual.eql?(expected)
        def comparison = 'eql?'
      end
    end
  end
end
