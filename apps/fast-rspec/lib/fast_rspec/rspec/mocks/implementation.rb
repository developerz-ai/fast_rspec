# frozen_string_literal: true

require 'fast_rspec/rspec/support/method_signature_verifier'

module RSpec
  module Mocks
    # What a mocked method does: up to three actions, the last of which gives the return value.
    class Implementation
      attr_accessor :initial_action, :inner_action, :terminal_action

      ruby2_keywords def call(*, &)
        result = initial_action.call(*, &) if initial_action
        result = inner_action.call(*, &) if inner_action
        result = terminal_action.call(*, &) if terminal_action
        result
      end

      def present? = !!(initial_action || inner_action || terminal_action)
    end

    # Shared by the actions that answer consecutive calls in turn and then repeat the last.
    class ConsecutiveImplementation
      def initialize(answers)
        @answers = answers
      end

      private

      def next_answer = @answers.size > 1 ? @answers.shift : @answers.first
    end
    private_constant :ConsecutiveImplementation

    class AndReturnImplementation < ConsecutiveImplementation
      # Without the `&`, Ruby 3.4 warns under -W:strict_unused_block that a block is ignored.
      def call(*_args, &) = next_answer
    end

    class AndInvokeImplementation < ConsecutiveImplementation
      ruby2_keywords def call(*, &) = next_answer.call(*, &)
    end

    class AndYieldImplementation
      def initialize(args_to_yield, eval_context, error_generator)
        @args_to_yield = args_to_yield
        @eval_context = eval_context
        @error_generator = error_generator
      end

      def call(*_args, &block)
        @error_generator.raise_missing_block_error(@args_to_yield) unless block

        signature = Support::BlockSignature.new(block)
        @args_to_yield.reduce(nil) do |_, args|
          unless Support::StrictSignatureVerifier.new(signature, args).valid?
            @error_generator.raise_wrong_arity_error(args, signature)
          end
          @eval_context ? @eval_context.instance_exec(*args, &block) : yield(*args)
        end
      end
    end

    # Takes the place of the whole Implementation, which it does not combine with.
    class AndWrapOriginalImplementation
      class CannotModifyFurtherError < StandardError
      end

      def initialize(method, block)
        @method = method
        @block = block
      end

      %i[initial_action= inner_action= terminal_action=].each do |name|
        define_method(name) do |_action|
          raise CannotModifyFurtherError, 'This method has already been configured ' \
                                          'to call the original implementation, and cannot be modified further.'
        end
      end

      def present? = true
      def inner_action = true

      ruby2_keywords def call(*, &) = @block.call(@method, *, &)
    end
  end
end
