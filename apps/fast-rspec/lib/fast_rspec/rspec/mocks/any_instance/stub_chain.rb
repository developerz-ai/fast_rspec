# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      class StubChain < Chain
        # What may come right before each, where nil is the start.
        PREDECESSORS = {
          and_return: [:with, nil], and_raise: [:with, nil], and_yield: [:with, :and_yield, nil],
          and_throw: [:with, nil], and_call_original: [:with, nil], and_wrap_original: [:with, nil]
        }.freeze
        private_constant :PREDECESSORS

        # Nobody waits for a stub.
        def expectation_fulfilled? = true

        private

        def create_message_expectation_on(instance)
          method_name, opts = @expectation_args
          stub = Mocks.space.proxy_for(instance).add_stub(method_name, opts.to_h, &@expectation_block)
          @recorder.stubs[stub.message] << stub
          pass_receiver_to_block_of(stub)
        end

        def verify_invocation_order(name)
          return if predecessors.fetch(name, [nil]).include?(last_customization)

          raise NoMethodError, "Undefined method #{name}"
        end

        def predecessors = PREDECESSORS
      end
    end
  end
end
