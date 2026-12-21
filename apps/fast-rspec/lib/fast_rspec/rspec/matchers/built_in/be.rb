# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class BeTruthy < BaseMatcher
        def failure_message = "expected: truthy value\n     got: #{actual_formatted}"
        def failure_message_when_negated = "expected: falsey value\n     got: #{actual_formatted}"

        private

        def match(_, actual) = !!actual
      end

      class BeFalsey < BaseMatcher
        def failure_message = "expected: falsey value\n     got: #{actual_formatted}"
        def failure_message_when_negated = "expected: truthy value\n     got: #{actual_formatted}"

        private

        def match(_, actual) = !actual
      end

      class BeNil < BaseMatcher
        def failure_message = "expected: nil\n     got: #{actual_formatted}"
        def failure_message_when_negated = "expected: not nil\n     got: nil"

        private

        def match(_, actual) = actual.nil?
      end

      # Renders the arguments in @args.
      module BeHelpers
        private

        def args_to_s
          @args.empty? ? '' : "(#{@args.map { |arg| Support::ObjectFormatter.format(arg) }.join(', ')})"
        end

        def args_to_sentence = EnglishPhrasing.list(@args)
      end

      # A bare `be`: truthy, or the left side of `be > 3`.
      class Be < BaseMatcher
        def initialize(*args)
          super()
          @args = args
        end

        def failure_message = "expected #{actual_formatted} to evaluate to true"
        def failure_message_when_negated = "expected #{actual_formatted} to evaluate to false"

        %i[== < <= >= > === =~].each do |operator|
          define_method(operator) { |operand| BeComparedTo.new(operand, operator) }
        end

        private

        def match(_, actual) = !!actual
      end

      class BeComparedTo < BaseMatcher
        ORDERINGS = %i[< > <= >=].freeze
        private_constant :ORDERINGS

        def initialize(operand, operator)
          super(operand)
          @operator = operator
        end

        # Values that cannot be compared match neither way.
        def matches?(actual)
          compare(actual)
        rescue ArgumentError, NoMethodError
          false
        end

        def does_not_match?(actual)
          !compare(actual)
        rescue ArgumentError, NoMethodError
          false
        end

        def failure_message
          "expected: #{@operator} #{expected_formatted}\n     got: #{' ' * @operator.size} #{actual_formatted}"
        end

        def failure_message_when_negated
          message = "`expect(#{actual_formatted}).not_to be #{@operator} #{expected_formatted}`"
          ORDERINGS.include?(@operator) ? "#{message} not only FAILED, it is a bit confusing." : message
        end

        def description = "be #{@operator} #{EnglishPhrasing.split_words(expected)}"

        private

        def compare(actual)
          @actual = actual
          actual.__send__(@operator, expected)
        end
      end
    end
  end
end
