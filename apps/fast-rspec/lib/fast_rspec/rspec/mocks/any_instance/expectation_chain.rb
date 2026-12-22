# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      class ExpectationChain < Chain
        def initialize(...)
          super
          @expectation_fulfilled = false
        end

        def expectation_fulfilled? = @expectation_fulfilled || constrained_to_any_of?(:never)
      end

      class PositiveExpectationChain < ExpectationChain
        private

        def create_message_expectation_on(instance)
          method_name, opts = @expectation_args
          proxy = Mocks.space.proxy_for(instance)
          pass_receiver_to_block_of(proxy.add_message_expectation(method_name, opts.to_h, &@expectation_block))
        end
      end
    end
  end
end
