# frozen_string_literal: true

require 'fast_rspec/rspec/support/object_formatter'

module RSpec
  module Mocks
    # Words and raises rspec-mocks' failures on behalf of one mocked object.
    class ErrorGenerator
      attr_writer :opts

      def initialize(target = nil)
        @target = target
      end

      # `opts[:message]`, the user's own message, replaces whatever would be said.
      def opts = @opts ||= {}

      def raise_unexpected_message_error(message, args)
        __raise "#{intro} received unexpected message :#{message} with #{format_args(args)}"
      end

      def raise_unexpected_message_args_error(expectation, args_for_multiple_calls, source_id = nil)
        __raise arguments_message(expectation, args_for_multiple_calls), nil, source_id
      end

      def raise_missing_default_stub_error(expectation, args_for_multiple_calls)
        __raise "#{arguments_message(expectation, args_for_multiple_calls)}\n " \
                "Please stub a default value first if message might be received with other args as well. \n"
      end

      def raise_similar_message_args_error(expectation, args_for_multiple_calls, backtrace_line = nil)
        __raise arguments_message(expectation, args_for_multiple_calls), backtrace_line
      end

      def raise_expectation_error(message, expected_received_count, argument_list_matcher, # rubocop:disable Metrics/ParameterLists
                                  actual_received_count, expectation_count_type, args,
                                  backtrace_line = nil, source_id = nil)
        expected_args = argument_list_matcher.expected_args
        expected = count_message(expected_received_count, expectation_count_type) +
                   method_call_args_description(expected_args) { !expected_args.empty? }
        received = count_message(actual_received_count) +
                   method_call_args_description(args) { actual_received_count.positive? && !args.empty? }
        __raise "(#{intro(:unwrapped)}).#{message}#{format_args(args)}\n    " \
                "expected: #{expected}\n    received: #{received}",
                backtrace_line, source_id
      end

      def raise_unimplemented_error(doubled_module, method_name, object)
        kind, other_reference, other_double =
          case object
          when InstanceVerifyingDouble then ['instance', ObjectMethodReference, 'class_double']
          when ClassVerifyingDouble then ['class', InstanceMethodReference, 'instance_double']
          end
        return __raise("#{doubled_module.description} does not implement: #{method_name}") unless kind

        implemented_there = other_reference.for(doubled_module, method_name).implemented?
        hint = ". Perhaps you meant to use `#{other_double}` instead?" if implemented_there
        __raise "the #{doubled_module.description} class does not implement the #{kind} method: #{method_name}#{hint}"
      end

      def raise_non_public_error(method_name, visibility)
        raise NoMethodError, "#{visibility} method `#{method_name}' called on #{intro}"
      end

      def raise_invalid_arguments_error(verifier)
        __raise verifier.error_message
      end

      def raise_expired_test_double_error
        raise ExpiredTestDoubleError,
              "#{intro} was originally created in one example but has leaked into " \
              "another example and can no longer be used. rspec-mocks' doubles are " \
              'designed to only last for one example, and you need to create a new ' \
              'one in each example you wish to use it for.'
      end

      def describe_expectation(verb, message, expected_received_count, _actual_received_count, args)
        "#{verb} #{message}#{format_args(args)} #{count_message(expected_received_count)}"
      end

      def raise_out_of_order_error(message)
        __raise "#{intro} received :#{message} out of order"
      end

      def raise_missing_block_error(args_to_yield)
        __raise "#{intro} asked to yield |#{arg_list(args_to_yield)}| but no block was passed"
      end

      def raise_wrong_arity_error(args_to_yield, signature)
        __raise "#{intro} yielded |#{arg_list(args_to_yield)}| to block with #{signature.description}"
      end

      def raise_only_valid_on_a_partial_double(method)
        __raise "#{intro} is a pure test double. `#{method}` is only available on a partial double."
      end

      def raise_expectation_on_unstubbed_method(method)
        __raise "#{intro} expected to have received #{method}, but that " \
                'object is not a spy or method has not been stubbed.'
      end

      def raise_expectation_on_mocked_method(method)
        __raise "#{intro} expected to have received #{method}, but that " \
                'method has been mocked instead of stubbed or spied.'
      end

      def raise_double_negation_error(wrapped_expression)
        __raise "Isn't life confusing enough? You've already set a " \
                'negative message expectation and now you are trying to ' \
                'negate it again with `never`. What does an expression like ' \
                "`#{wrapped_expression}.not_to receive(:msg).never` even mean?"
      end

      def raise_verifying_double_not_defined_error(reference)
        notify VerifyingDoubleNotDefinedError.new(
          "#{reference.description.inspect} is not a defined constant. " \
          'Perhaps you misspelt it? ' \
          'Disable check with `verify_doubled_constant_names` configuration option.'
        )
      end

      def raise_have_received_disallowed(type, reason)
        __raise "Using #{type}(...) with the `have_received` matcher is not supported#{reason}."
      end

      def raise_cant_constrain_count_for_negated_have_received_error(count_constraint)
        __raise "can't use #{count_constraint} when negative"
      end

      def raise_method_not_stubbed_error(method_name)
        __raise "The method `#{method_name}` was not stubbed or was already unstubbed"
      end

      def raise_already_invoked_error(message, calling_customization)
        notify MockExpectationAlreadyInvokedError.new(
          "The message expectation for #{intro}.#{message} has already been invoked " \
          "and cannot be modified further (e.g. using `#{calling_customization}`). All message expectation " \
          'customizations must be applied before it is used for the first time.'
        )
      end

      def raise_expectation_on_nil_error(method_name)
        __raise expectation_on_nil_message(method_name)
      end

      def expectation_on_nil_message(method_name)
        setting = '`RSpec::Mocks.configuration.allow_message_expectations_on_nil`'
        "An expectation of `:#{method_name}` was set on `nil`. " \
          "To allow expectations on `nil` and suppress this message, set #{setting} to `true`. " \
          "To disallow expectations on `nil`, set #{setting} to `false`"
      end

      # The mocked object as messages name it.
      def intro(unwrapped = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
        case @target
        when TestDouble then TestDoubleFormatter.format(@target, unwrapped)
        when Class
          text = "#{@target.inspect} (class)"
          unwrapped ? text : "#<#{text}>"
        when nil then 'nil'
        else @target.inspect
        end
      end

      # The block says whether plain arguments are worth listing.
      def method_call_args_description(args, generic_prefix = ' with arguments: ', matcher_prefix = ' with ')
        case args.first
        when ArgumentMatchers::AnyArgsMatcher then "#{matcher_prefix}any arguments"
        when ArgumentMatchers::NoArgsMatcher then "#{matcher_prefix}no arguments"
        else yield ? "#{generic_prefix}#{format_args(args)}" : ''
        end
      end

      private

      def __raise(message, backtrace_line = nil, source_id = nil)
        exception = MockExpectationError.new(opts[:message] || message)
        prepend_to_backtrace(exception, backtrace_line) if backtrace_line
        notify(exception, source_id: source_id)
      end

      # Points at where the expectation was set, since nothing else in the stack does. Raised
      # first, because `caller` and a raised backtrace differ on JRuby.
      def prepend_to_backtrace(exception, line)
        raise exception
      rescue MockExpectationError
        exception.set_backtrace([line, *exception.backtrace])
      end

      def notify(exception, options = {})
        Support.notify_failure(exception, options)
      end

      def arguments_message(expectation, args_for_multiple_calls)
        expected_args = expectation.expected_args
        expected_label, actual_label = keyword_labels(expected_args.last, args_for_multiple_calls.last.last)
        message = "#{intro} received #{expectation.message.inspect} with unexpected arguments\n  " \
                  "expected: #{format_args(expected_args)}#{expected_label}\n       " \
                  "got: #{format_received_args(args_for_multiple_calls)}#{actual_label}"
        return message unless args_for_multiple_calls.one?

        diff = diff_of(expected_args, args_for_multiple_calls.first)
        # Only then: a pattern does not match a diff in UTF-16, which could not be colored either.
        visible = Mocks.configuration.color? ? diff.gsub(/\e\[\d+m/, '') : diff
        visible.strip.empty? ? message : "#{message}\nDiff:#{diff}"
      end

      # A hash and keywords look the same, so say which is which when only that differs.
      def keyword_labels(expected, actual)
        return unless Hash === expected && Hash === actual

        labels = [expected, actual].map do |hash|
          Hash.ruby2_keywords_hash?(hash) ? ' (keyword arguments)' : ' (options hash)'
        end
        labels if labels.uniq.size > 1
      end

      def diff_of(expected_args, actual_args)
        expected = expected_args.map { |arg| Support.rspec_description_for_object(arg) }
        # Two single strings are compared as text, line by line.
        if [expected, actual_args].all? { |args| args.size == 1 && String === args.first }
          expected = expected.first
          actual_args = actual_args.first
        end
        Support::Differ.new(color: Mocks.configuration.color?).diff(actual_args, expected)
      end

      def format_args(args) = args.empty? ? '(no args)' : "(#{arg_list(args)})"

      def arg_list(args) = args.map { |arg| Support::ObjectFormatter.format(arg) }.join(', ')

      def format_received_args(args_for_multiple_calls)
        args_for_multiple_calls.tally.map do |args, count|
          times = " (#{times(count)})" if args_for_multiple_calls.size > 1
          "#{format_args(args)}#{times}"
        end.join("\n            ")
      end

      def count_message(count, type = nil)
        return "at least #{times(count.abs)}" if count.negative? || type == :at_least
        return "at most #{times(count)}" if type == :at_most

        times(count)
      end

      def times(count) = "#{count} time#{'s' unless count == 1}"
    end
  end
end
