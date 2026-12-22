# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class BeAKindOf < BaseMatcher
        private

        # Not `Class === actual`: a proxy may answer `kind_of?` for what it stands for.
        def match(expected, actual)
          actual.kind_of?(expected) # rubocop:disable Style/ClassCheck -- the method users stub
        rescue NoMethodError
          raise ArgumentError, "The #{matcher_name} matcher requires that the actual object " \
                               'responds to #kind_of? method but a `NoMethodError` was encountered instead.'
        end
      end
    end
  end
end
