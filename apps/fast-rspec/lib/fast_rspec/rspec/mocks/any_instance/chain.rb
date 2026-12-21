# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/any_instance'

module RSpec
  module Mocks
    module AnyInstance
      # Records the fluent calls that follow `receive`, to repeat them on an instance. A
      # subclass provides `create_message_expectation_on(instance)`.
      class Chain
        # Each is recorded; the names are MessageExpectation's. As with spies, keywords and an
        # options hash are the same here.
        module Customizations
          %i[and_return and_raise and_throw and_yield and_call_original and_wrap_original with
             once twice thrice exactly times time never at_least at_most].each do |name|
            define_method(name) { |*args, &block| record(name, args, block) }
          end
        end

        include Customizations

        def initialize(recorder, *args, &block)
          @recorder = recorder
          @expectation_args = args
          @expectation_block = block
          @argument_list_matcher = ArgumentListMatcher::MATCH_ALL
          @customizations = []
        end

        def playback!(instance)
          @customizations.reduce(create_message_expectation_on(instance)) do |target, (name, args, block)|
            target.__send__(name, *args, &block)
          end
        end

        def constrained_to_any_of?(*constraints)
          @customizations.any? { |name, _| constraints.include?(name) }
        end

        def matches_args?(*) = @argument_list_matcher.args_match?(*)

        def expectation_fulfilled!
          @expectation_fulfilled = true
        end

        def never
          if constrained_to_any_of?(:never)
            AnyInstance.error_generator.raise_double_negation_error('expect_any_instance_of(MyClass)')
          end
          super
        end

        def with(*, &)
          @argument_list_matcher = ArgumentListMatcher.new(*)
          super
        end

        private

        def record(name, args, block)
          verify_invocation_order(name)
          @customizations << [name, args, block]
          self
        end

        def verify_invocation_order(_name) = nil

        def last_customization = @customizations.last&.first

        # Ends in what the user's block gets as its first argument.
        def pass_receiver_to_block_of(message_expectation)
          if Mocks.configuration.yield_receiver_to_any_instance_implementation_blocks?
            message_expectation.and_yield_receiver_to_implementation
          end
          message_expectation
        end
      end
    end
  end
end
