# frozen_string_literal: true

module RSpec
  module Mocks
    # Sets up `a.b.c` so that each message answers with a double that answers the next.
    class MessageChain
      attr_reader :object, :chain, :block

      # The chain is given as `:a, :b`, as 'a.b', or with the last answer as `:a, b: 1`.
      def initialize(object, *chain, &block)
        if Hash === chain.last
          *chain, last = chain
          last.each do |message, value|
            chain << message
            block = proc { value }
          end
        end
        @object = object
        @chain = chain.join('.').split('.')
        @block = block
      end

      # Returns the message expectation for the last link.
      def setup_chain
        *links, last = chain
        final_object = links.reduce(object) { |receiver, message| follow(receiver, message) }
        expectation(final_object, last, &block)
      end

      private

      # Continues from what an earlier chain already set up, if there is one.
      def follow(receiver, message)
        proxy = Mocks.space.proxy_for(receiver)
        if (stub = proxy.find_matching_method_stub(message.to_sym))
          stub.invoke(nil)
        elsif (expected = proxy.find_matching_expectation(message.to_sym))
          expected.invoke_without_incrementing_received_count(nil)
        else
          Double.new.tap { |link| expectation(receiver, message) { link } }
        end
      end
    end

    class ExpectChain < MessageChain
      def self.expect_chain_on(object, ...) = new(object, ...).setup_chain

      private

      def expectation(object, message, &) = Mocks.expect_message(object, message, {}, &)
    end

    class StubChain < MessageChain
      def self.stub_chain_on(object, ...) = new(object, ...).setup_chain

      private

      def expectation(object, message, &) = Mocks.allow_message(object, message, {}, &)
    end
  end
end
