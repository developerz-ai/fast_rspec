# frozen_string_literal: true

module RSpec
  module Mocks
    module Matchers
      class ReceiveMessageChain
        include Matcher

        def initialize(chain, &block)
          @chain = chain
          @block = block
          @recorded_customizations = []
        end

        %i[with and_return and_invoke and_throw and_raise and_yield and_call_original].each do |name|
          define_method(name) do |*args, &block|
            @recorded_customizations << ExpectationCustomization.new(name, args, block)
            self
          end
        end

        def matcher_name = 'receive_message_chain'

        def description
          names = @chain.map { |part| Hash === part ? part.keys.first : part }
          "receive message chain #{names.join('.')}"
        end

        def setup_allowance(subject, &block)
          customize(StubChain.stub_chain_on(subject, *@chain, &@block || block))
        end

        def setup_expectation(subject, &block)
          customize(ExpectChain.expect_chain_on(subject, *@chain, &@block || block))
        end
        alias matches? setup_expectation

        def setup_any_instance_allowance(subject, &block)
          customize(Mocks.space.any_instance_proxy_for(subject).stub_chain(*@chain, &@block || block))
        end

        def setup_any_instance_expectation(subject, &block)
          customize(Mocks.space.any_instance_proxy_for(subject).expect_chain(*@chain, &@block || block))
        end

        def setup_negative_expectation(*_args)
          raise NegationUnsupportedError,
                '`expect(...).not_to receive_message_chain` is not supported ' \
                "since it doesn't really make sense. What would it even mean?"
        end
        alias does_not_match? setup_negative_expectation

        private

        def customize(expectation)
          @recorded_customizations.each { |customization| customization.playback_onto(expectation) }
        end
      end
    end
  end
end
