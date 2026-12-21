# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # `expect_any_instance_of(...).to receive_message_chain`
      class ExpectChainChain < StubChain
        def initialize(...)
          super
          @expectation_fulfilled = false
        end

        def expectation_fulfilled? = @expectation_fulfilled

        def playback!(instance)
          super.tap { @expectation_fulfilled = true }
        end

        private

        def create_message_expectation_on(instance)
          Mocks::ExpectChain.expect_chain_on(instance, *@expectation_args, &@expectation_block)
        end

        def predecessors = {}
      end
    end
  end
end
