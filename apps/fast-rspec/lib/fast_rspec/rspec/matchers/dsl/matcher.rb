# frozen_string_literal: true

module RSpec
  module Matchers
    module DSL
      # An instance of a matcher made with `define`. The declarations close over the expected
      # values, so they are evaluated anew, on the singleton class, for each instance.
      class Matcher
        include DefaultImplementations
        include Matchers
        include Composable
        extend Macros
        extend Macros::Deprecated

        attr_reader :actual, :rescued_exception, :block_arg, :name, :expected_as_array

        def initialize(name, declarations, matcher_execution_context, *expected, &block_arg)
          @name = name
          @actual = nil
          @expected_as_array = expected
          @matcher_execution_context = matcher_execution_context
          @chained_method_clauses = []
          @block_arg = block_arg

          user_method_defs = Module.new
          singleton_class.include(user_method_defs)
          singleton_class.instance_variable_set(:@user_method_defs, user_method_defs)
          Support::WithKeywordsWhenNeeded.class_exec(singleton_class, *expected, &declarations)
        end

        def expected = expected_as_array.size == 1 ? expected_as_array.first : expected_as_array

        def inspect = "#<#{self.class.name} #{name}>"

        # The example's methods and `let`s are available inside a matcher.
        def respond_to_missing?(method, include_private = false)
          super || @matcher_execution_context.respond_to?(method, include_private)
        end

        private

        def actual_arg_for(block) = block.arity.zero? ? [] : [@actual]

        ruby2_keywords def method_missing(method, *, &)
          return super unless @matcher_execution_context.respond_to?(method)

          @matcher_execution_context.__send__(method, *, &)
        end
      end
    end
  end
end
