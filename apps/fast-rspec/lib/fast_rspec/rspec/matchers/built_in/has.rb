# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/be'

module RSpec
  module Matchers
    module BuiltIn
      # `be_foo(1)` and `have_foo(1)`: asks the object `foo?(1)` or `has_foo?(1)`.
      class DynamicPredicate < BaseMatcher
        include BeHelpers

        ruby2_keywords def initialize(method_name, *args, &block)
          super()
          @method_name = method_name
          @args = args
          @block = block
        end

        def matches?(actual, &block)
          answers?(true, actual, block)
        end

        def does_not_match?(actual, &block)
          answers?(false, actual, block)
        end

        def failure_message = failure_message_expecting(true)
        def failure_message_when_negated = failure_message_expecting(false)

        def description = "#{EnglishPhrasing.split_words(@method_name)}#{args_to_sentence}"

        private

        def answers?(wanted, actual, block)
          @actual = actual
          @block ||= block
          return false unless predicate_accessible?

          @predicate_result = actual.__send__(predicate_method_name, *@args, &@block)
          wanted == (strict? ? @predicate_result : !!@predicate_result)
        end

        def strict? = Expectations.configuration.strict_predicate_matchers?

        def root = @method_name.to_s[self.class::REGEX, 1]

        def predicate_method_name = predicate

        def predicate_accessible? = really_responds_to?(predicate)

        # A null object responds to everything, which says nothing about the predicate.
        def really_responds_to?(method)
          return false unless @actual.respond_to?(method)

          !(defined?(Mocks::Double) && Mocks::Double === @actual) || @actual.methods.include?(method)
        end

        def failure_message_expecting(value)
          unless predicate_accessible?
            return "expected #{actual_formatted} to respond to `#{predicate}`#{failure_to_respond_explanation}"
          end

          "expected `#{actual_formatted}.#{predicate}#{args_to_s}` to #{outcome(value)}, " \
            "got #{description_of(@predicate_result)}"
        end

        def outcome(value)
          return "return #{value}" if strict?

          value ? 'be truthy' : 'be falsey'
        end

        def failure_to_respond_explanation
          " but `#{predicate}` is a private method" if private_predicate?
        end

        def private_predicate? = @actual.private_methods.include?(predicate)
      end

      class Has < DynamicPredicate
        REGEX = HAS_REGEX

        private

        def predicate = @predicate ||= :"has_#{root}?"
      end

      class BePredicate < DynamicPredicate
        REGEX = BE_PREDICATE_REGEX
        BOOLEANS = { true?: '`be true` or `be_truthy`', false?: '`be false` or `be_falsey`' }.freeze
        private_constant :BOOLEANS

        private

        def predicate = @predicate ||= :"#{root}?"

        # So that `be_exist` can ask `exists?`.
        def present_tense_predicate = :"#{root}s?"

        def predicate_method_name = actual.respond_to?(predicate) ? predicate : present_tense_predicate

        def predicate_accessible? = super || really_responds_to?(present_tense_predicate)

        def failure_to_respond_explanation
          super || (" or perhaps you meant #{BOOLEANS[predicate]}" if BOOLEANS.key?(predicate))
        end
      end
    end
  end
end
