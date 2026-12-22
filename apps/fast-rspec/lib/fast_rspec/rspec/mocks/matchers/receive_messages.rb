# frozen_string_literal: true

module RSpec
  module Mocks
    module Matchers
      class ReceiveMessages
        include Matcher

        def initialize(message_return_value_hash)
          @return_values = message_return_value_hash
          @backtrace_line = CallerFilter.first_non_rspec_line
        end

        def matcher_name = 'receive_messages'

        def description = "receive messages: #{@return_values.inspect}"

        def setup_expectation(subject, &block)
          warn_about_block if block
          proxy = Mocks.space.proxy_for(subject)
          @return_values.each { |message, value| proxy.add_simple_expectation(message, value, @backtrace_line) }
        end
        alias matches? setup_expectation

        def setup_negative_expectation(_subject)
          raise NegationUnsupportedError,
                '`expect(...).to_not receive_messages` is not supported since it ' \
                "doesn't really make sense. What would it even mean?"
        end
        alias does_not_match? setup_negative_expectation

        def setup_allowance(subject, &block)
          warn_about_block if block
          proxy = Mocks.space.proxy_for(subject)
          @return_values.each { |message, value| proxy.add_simple_stub(message, value) }
        end

        def setup_any_instance_expectation(subject, &block)
          warn_about_block if block
          proxy = Mocks.space.any_instance_proxy_for(subject)
          @return_values.each { |message, value| proxy.should_receive(message).and_return(value) }
        end

        def setup_any_instance_allowance(subject, &block)
          warn_about_block if block
          Mocks.space.any_instance_proxy_for(subject).stub(@return_values)
        end

        def warn_about_block
          raise "Implementation blocks aren't supported with `receive_messages`"
        end
      end
    end
  end
end
