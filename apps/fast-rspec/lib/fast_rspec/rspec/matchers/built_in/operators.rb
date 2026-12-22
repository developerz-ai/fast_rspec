# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # `x.should == y`: what `should` returns when it is given no matcher.
      class OperatorMatcher
        class << self
          # Lets a library say that, for instances of klass, an operator means a certain matcher.
          def register(klass, operator, matcher)
            (registry[klass] ||= {})[operator] = matcher
          end

          def unregister(klass, operator)
            registry[klass]&.delete(operator)
          end

          def get(klass, operator)
            klass.ancestors.each do |ancestor|
              matcher = registry.dig(ancestor, operator)
              return matcher if matcher
            end
            nil
          end

          # Shared by the subclasses.
          def registry = OperatorMatcher.instance_variable_get(:@registry)
        end

        @registry = {}
        register Enumerable, '=~', ContainExactly

        def initialize(actual)
          @actual = actual
        end

        %w[== === =~ > >= < <=].each do |operator|
          define_method(operator) do |expected|
            matcher = OperatorMatcher.get(@actual.class, operator) unless own_implementation?(operator)
            if matcher
              @actual.__send__(Matchers.last_expectation_handler.should_method, matcher.new(expected))
            else
              apply(operator, expected)
            end
          end
        end

        { '!=' => '==', '!~' => '=~' }.each do |negative, positive|
          define_method(negative) do |_expected|
            handler = Matchers.last_expectation_handler
            raise "RSpec does not support `#{handler.should_method} #{negative} expected`.  " \
                  "Use `#{handler.opposite_should_method} #{positive} expected` instead."
          end
        end

        def fail_with_message(message)
          Expectations.fail_with(message, @expected, @actual)
        end

        def description = "#{@operator} #{Support::ObjectFormatter.format(@expected)}"

        private

        # Kernel's versions compare identity, or nothing at all.
        def own_implementation?(operator)
          Support.method_handle_for(@actual, operator).owner != ::Kernel
        rescue NameError
          false
        end

        def apply(operator, expected)
          Matchers.last_matcher = self
          @operator = operator
          @expected = expected
          check(@actual.__send__(operator, expected))
        end

        def expected_formatted = Support::ObjectFormatter.format(@expected)
        def actual_formatted = Support::ObjectFormatter.format(@actual)
      end

      class PositiveOperatorMatcher < OperatorMatcher
        private

        def check(result)
          return true if result

          if %w[== === =~].include?(@operator)
            fail_with_message("expected: #{expected_formatted}\n     got: #{actual_formatted} (using #{@operator})")
          else
            fail_with_message("expected: #{@operator} #{expected_formatted}\n     " \
                              "got: #{' ' * @operator.size} #{actual_formatted}")
          end
        end
      end

      class NegativeOperatorMatcher < OperatorMatcher
        private

        def check(result)
          return false unless result

          fail_with_message("expected not: #{@operator} #{expected_formatted}\n         " \
                            "got: #{' ' * @operator.size} #{actual_formatted}")
        end
      end
    end
  end
end
