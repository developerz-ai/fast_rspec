# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class BeAnInstanceOf < BaseMatcher
        def description = "be an instance of #{expected}"

        private

        def match(expected, actual)
          actual.instance_of?(expected)
        rescue NoMethodError
          raise ArgumentError, "The #{matcher_name} matcher requires that the actual object " \
                               'responds to #instance_of? method but a `NoMethodError` was encountered instead.'
        end
      end
    end
  end
end
