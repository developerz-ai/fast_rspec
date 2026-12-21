# frozen_string_literal: true

module RSpec
  module Mocks
    module Matchers
      # A fluent call made on a matcher, kept until there is an expectation to make it on.
      class ExpectationCustomization
        attr_accessor :block

        def initialize(method_name, args, block)
          @method_name = method_name
          @args = args
          @block = block
        end

        def playback_onto(expectation)
          expectation.__send__(@method_name, *@args, &@block)
        end
      end
    end
  end
end
