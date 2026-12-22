# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class RaiseError < BaseMatcher
        include BlockExpectation

        # Tells `raise_error` from `raise_error(nil)`.
        UndefinedValue = Object.new.freeze

        ADVICE = 'This message can be suppressed by setting: ' \
                 '`RSpec::Expectations.configuration.on_potential_false_positives = :nothing`'
        private_constant :ADVICE

        def initialize(expected_error_or_message, expected_message, &block)
          super()
          @block = block
          @actual_error = nil
          @bare = UndefinedValue.equal?(expected_error_or_message)
          @nil_given = expected_error_or_message.nil?
          @expected_error = Exception
          @expected_message = expected_message

          case expected_error_or_message
          when nil, UndefinedValue then nil
          when String, Regexp then @expected_message = expected_error_or_message
          else @expected_error = expected_error_or_message
          end
        end

        def with_message(expected_message)
          if @expected_message
            raise '`expect { }.to raise_error(message).with_message(message)` is not valid. ' \
                  'The matcher only allows the expected message to be specified once'
          end

          @bare = false
          @expected_message = expected_message
          self
        end

        def matches?(given_proc, &block)
          @block ||= block
          return false unless raises_expected_error?(given_proc)
          return true unless @block

          block_accepts_error?
        ensure
          warn_about_vague_expectation if Proc === given_proc
        end

        def does_not_match?(given_proc)
          warn_about_specific_negation
          !raises_expected_error?(given_proc) && Proc === given_proc
        end

        def expects_call_stack_jump? = true

        def failure_message
          @block_failed ? actual_error_message : "expected #{expected_error}#{given_error}"
        end

        def failure_message_when_negated = "expected no #{expected_error}#{given_error}"

        def description = "raise #{expected_error}"

        private

        def raises_expected_error?(given_proc)
          @given_proc = given_proc
          @block_failed = false
          return false unless Proc === given_proc

          begin
            given_proc.call
          rescue Exception => @actual_error # rubocop:disable Lint/RescueException, Naming/RescuedExceptionsVariableName
            return error_expected? && message_expected?
          end
          false
        end

        # A string or regexp nested in a compound matcher may be meant for the message.
        def error_expected?
          values_match?(@expected_error, @actual_error) || values_match?(@expected_error, actual_error_message)
        end

        def message_expected?
          @expected_message.nil? || values_match?(@expected_message, actual_error_message.to_s)
        end

        def block_accepts_error?
          @block.call(@actual_error)
          true
        rescue Exception => @actual_error # rubocop:disable Lint/RescueException, Naming/RescuedExceptionsVariableName
          @block_failed = true
          false
        end

        # did_you_mean and friends decorate `message`; `original_message` is what was raised.
        def actual_error_message
          return unless @actual_error

          @actual_error.respond_to?(:original_message) ? @actual_error.original_message : @actual_error.message
        end

        def expected_error
          case @expected_message
          when nil
            text = description_of(@expected_error)
            Support.is_a_matcher?(@expected_error) ? "Exception with #{text}" : text
          when Regexp then "#{@expected_error} with message matching #{description_of(@expected_message)}"
          else "#{@expected_error} with #{description_of(@expected_message)}"
          end
        end

        def given_error
          return ' but was not given a block' unless Proc === @given_proc
          return ' but nothing was raised' unless @actual_error

          backtrace = Matchers.configuration.backtrace_formatter.format_backtrace(@actual_error.backtrace)
          [", got #{description_of(@actual_error)} with backtrace:", *backtrace].join("\n  # ")
        end

        def warn_about_vague_expectation
          if @bare && !@block
            warn_about_false_positive(vague_text('without providing a specific error or message risks'))
          end
          return unless @nil_given

          warn_about_false_positive(vague_text('with a `nil` error is probably unintentional, it risks'))
        end

        def vague_text(problem)
          raised = "Actual error raised was #{description_of(@actual_error)}. " if @actual_error
          "Using the `raise_error` matcher #{problem} false positives, since `raise_error` " \
            'will match when Ruby raises a `NoMethodError`, `NameError` or ' \
            '`ArgumentError`, potentially allowing the expectation to pass ' \
            'without even executing the method you are intending to call. ' \
            "#{raised}Instead consider providing a specific error class or message. #{ADVICE}"
        end

        def warn_about_specific_negation
          arguments = if @expected_error != Exception
                        "SpecificErrorClass#{', message' if @expected_message}"
                      elsif @expected_message then 'message'
                      elsif @nil_given then 'nil'
                      end
          return unless arguments

          warn_about_false_positive(
            "Using `expect { }.not_to raise_error(#{arguments})` risks false positives, since literally " \
            'any other error would cause the expectation to pass, ' \
            'including those raised by Ruby (e.g. `NoMethodError`, `NameError` ' \
            'and `ArgumentError`), meaning the code you are intending to test ' \
            'may not even get reached. Instead consider using ' \
            '`expect { }.not_to raise_error` or `expect { }.to raise_error' \
            "(DifferentSpecificErrorClass)`. #{ADVICE}"
          )
        end

        def warn_about_false_positive(message)
          Expectations.configuration.false_positives_handler.call(message)
        end
      end
    end
  end
end
