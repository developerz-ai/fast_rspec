# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class ThrowSymbol < BaseMatcher
        include BlockExpectation

        def initialize(expected_symbol = nil, expected_arg = nil)
          super()
          @expected_symbol = expected_symbol
          @expected_arg = expected_arg
          @caught_symbol = @caught_arg = nil
        end

        def matches?(given_proc)
          @block = given_proc
          return false unless Proc === given_proc

          run(given_proc)
          return !@caught_symbol.nil? unless @expected_symbol

          @caught_symbol == @expected_symbol && (@expected_arg.nil? || values_match?(@expected_arg, @caught_arg))
        end

        def does_not_match?(given_proc) = !matches?(given_proc) && Proc === given_proc

        def failure_message = "expected #{expected_throw('a Symbol')} to be thrown, #{outcome}"

        def failure_message_when_negated
          "expected #{expected_throw('no Symbol')}#{' not' if @expected_symbol} to be thrown, #{outcome}"
        end

        def description = "throw #{expected_throw('a Symbol')}"

        def expects_call_stack_jump? = true

        private

        def run(given_proc)
          @caught_symbol = @caught_arg = nil
          return given_proc.call unless @expected_symbol

          thrown = true
          @caught_arg = catch(@expected_symbol) do
            given_proc.call
            thrown = false
            nil
          end
          @caught_symbol = @expected_symbol if thrown
        rescue UncaughtThrowError => e
          raise unless Symbol === e.tag

          @caught_symbol = e.tag
        end

        def expected_throw(any_symbol) = describe(@expected_symbol || any_symbol, @expected_arg)

        def outcome
          return 'but was not a block' unless Proc === @block

          "got #{describe(@caught_symbol || 'nothing', @caught_arg)}"
        end

        def describe(symbol, arg)
          name = symbol.is_a?(String) ? symbol : description_of(symbol)
          if arg then "#{name} with #{description_of(arg)}"
          elsif @expected_arg && @caught_symbol == @expected_symbol then "#{name} with no argument"
          else name
          end
        end
      end
    end
  end
end
