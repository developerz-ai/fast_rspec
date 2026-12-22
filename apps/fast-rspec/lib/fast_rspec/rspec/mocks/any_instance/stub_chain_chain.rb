# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # `allow_any_instance_of(...).to receive_message_chain`
      class StubChainChain < StubChain
        private

        def create_message_expectation_on(instance)
          Mocks::StubChain.stub_chain_on(instance, *@expectation_args, &@expectation_block)
        end

        # Only one customization may follow.
        def predecessors = {}
      end
    end
  end
end
