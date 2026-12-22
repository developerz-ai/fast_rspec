# frozen_string_literal: true

module RSpec
  module Mocks
    module Matchers
      class Receive
        include Matcher

        def initialize(message, block)
          @message = message
          @block = block
          @recorded_customizations = []
        end

        %i[and_return and_invoke and_call_original and_wrap_original and_raise and_throw and_yield
           exactly at_least at_most times time never once twice thrice with ordered].each do |name|
          define_method(name) do |*args, &block|
            @recorded_customizations << ExpectationCustomization.new(name, args, block)
            self
          end
          ruby2_keywords name
        end

        def matcher_name = 'receive'

        def description = @expectation ? @expectation.description_for('receive') : "receive #{@message}"

        def setup_expectation(subject, &block)
          warn_if_any_instance('expect', subject)
          @expectation = set_up(proxy_of(subject), :add_message_expectation, block)
        end
        alias matches? setup_expectation

        def setup_negative_expectation(subject, &)
          @recorded_customizations.unshift(ExpectationCustomization.new(:never, [], nil))
          setup_expectation(subject, &)
        end
        alias does_not_match? setup_negative_expectation

        def setup_allowance(subject, &block)
          warn_if_any_instance('allow', subject)
          set_up(proxy_of(subject), :add_stub, block)
        end

        def setup_any_instance_expectation(subject, &block)
          set_up(any_instance_of(subject), :should_receive, block)
        end

        def setup_any_instance_negative_expectation(subject, &block)
          set_up(any_instance_of(subject), :should_not_receive, block)
        end

        def setup_any_instance_allowance(subject, &block)
          set_up(any_instance_of(subject), :stub, block)
        end

        private

        def proxy_of(subject) = Mocks.space.proxy_for(subject)
        def any_instance_of(subject) = Mocks.space.any_instance_proxy_for(subject)

        # A `do ... end` block binds to `to`, though it was meant for the last call in the chain,
        # which may have been given one itself.
        def set_up(host, method, block)
          if (last = @recorded_customizations.last)
            last.block ||= block
            block = nil
          end
          expectation = host.__send__(method, @message.to_sym, &@block || block)
          @recorded_customizations.each { |customization| customization.playback_onto(expectation) }
          expectation
        end

        def warn_if_any_instance(expression, subject)
          # Not loaded means there cannot be one.
          return if Mocks.autoload?(:AnyInstance) || !(AnyInstance::Proxy === subject)

          RSpec.warning("`#{expression}(#{subject.klass}.any_instance).to` " \
                        'is probably not what you meant, it does not operate on ' \
                        "any instance of `#{subject.klass}`. " \
                        "Use `#{expression}_any_instance_of(#{subject.klass}).to` instead.")
        end
      end
    end
  end
end
