# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'
require 'fast_rspec/rspec/mocks/implementation'

module RSpec
  module Mocks
    # For `receive_messages` and `double(a: 1)`: one answer, whatever the arguments.
    class SimpleMessageExpectation
      def initialize(message, response, error_generator, backtrace_line = nil)
        @message = message
        @response = response
        @error_generator = error_generator
        @backtrace_line = backtrace_line
        @received = false
      end

      def invoke(*_args, &)
        @received = true
        @response
      end

      def matches?(message, *_args) = @message == message

      def called_max_times? = false

      def unadvise = nil

      def verify_messages_received
        return if @received

        @error_generator.raise_expectation_error(
          @message, 1, ArgumentListMatcher::MATCH_ALL, 0, nil, [], @backtrace_line
        )
      end
    end

    # What `receive` sets up, as a stub or as an expectation: which calls it is for, how many
    # there should be and what they do. The public methods are the fluent interface.
    class MessageExpectation
      # The bookkeeping that proxies, matchers and order groups use.
      module ImplementationDetails
        COUNTS = { once: 1, twice: 2, thrice: 3 }.freeze
        # One lock for all: it is held for an addition only.
        COUNT_MUTEX = Support::Mutex.new
        private_constant :COUNTS, :COUNT_MUTEX

        attr_reader :message, :orig_object, :type, :error_generator, :implementation

        def initialize(error_generator, expectation_ordering, expected_from, method_double,
                       type = :expectation, opts = {}, &implementation_block)
          @error_generator = error_generator
          @error_generator.opts = error_generator.opts.merge(opts) unless opts.empty?
          @order_group = expectation_ordering
          @expected_from = expected_from
          @method_double = method_double
          @orig_object = method_double.object
          @message = method_double.method_name
          @type = type
          @order_group.register(self) unless type == :stub

          @argument_list_matcher = ArgumentListMatcher::MATCH_ALL
          @expected_received_count = type == :expectation ? 1 : :any
          @count_type = nil # :at_least, :at_most or :exactly once one was asked for
          @actual_received_count = 0
          @ordered = false
          @args_to_yield = @eval_context = nil
          @yield_receiver_to_implementation_block = false
          @failing_in = nil
          @implementation = Implementation.new
          @implementation.inner_action = implementation_block
        end

        def expected_args = @argument_list_matcher.expected_args

        # `allow_any_instance_of` passes the instance to the block.
        def and_yield_receiver_to_implementation
          @yield_receiver_to_implementation_block = true
          self
        end

        def yield_receiver_to_implementation_block? = @yield_receiver_to_implementation_block

        ruby2_keywords def matches?(message, *)
          @message == message && @argument_list_matcher.args_match?(*)
        end

        ruby2_keywords def matches_name_but_not_args(message, *)
          @message == message && !@argument_list_matcher.args_match?(*)
        end

        # A real call: counts, and may exceed what was expected.
        ruby2_keywords def invoke(parent_stub, *args, &block)
          return perform(0, false, parent_stub, args, block) if failing_in_this_thread?

          perform(1, true, parent_stub, args, block)
        end

        # Replays a recorded call for a spy, which is judged at the end.
        ruby2_keywords def safe_invoke(parent_stub, *args, &block)
          perform(1, false, parent_stub, args, block)
        end

        ruby2_keywords def invoke_without_incrementing_received_count(parent_stub, *args, &block)
          perform(0, true, parent_stub, args, block)
        end

        def negative?
          # The count may also be :any.
          @expected_received_count.eql?(0) && @count_type != :at_least
        end

        def ignoring_args? = @expected_received_count == :any

        def called_max_times?
          !ignoring_args? && @count_type != :at_least && @expected_received_count.positive? &&
            @actual_received_count >= @expected_received_count
        end

        def expected_messages_received?
          return true if ignoring_args? || @actual_received_count == @expected_received_count

          case @count_type
          when :at_least then @actual_received_count > @expected_received_count
          when :at_most then @actual_received_count < @expected_received_count
          else false
          end
        end

        def actual_received_count_matters? = !@count_type.nil?

        def increase_actual_received_count!(by = 1)
          COUNT_MUTEX.synchronize { @actual_received_count += by }
        end

        def verify_messages_received
          generate_error unless expected_messages_received?
        end

        def ensure_expected_ordering_received!
          @order_group.verify_invocation_order(self) if ordered?
          true
        end

        def ordered? = @ordered

        # Calls with other arguments, which would explain why the expected one is missing.
        def similar_messages = @similar_messages ||= []

        def advise(*args)
          similar_messages << args
        end

        # Upstream drops the advice that matches any received call. Advice is only ever taken
        # from a call this proxy has already recorded, and the record is cleared only on reset,
        # so all of it matches: clearing gives the same result without rescanning the history.
        def unadvise
          @similar_messages&.clear
        end

        def generate_error
          if similar_messages.empty?
            raise_count_error(@actual_received_count, expected_args, @expected_from)
          else
            @error_generator.raise_similar_message_args_error(self, similar_messages, @expected_from)
          end
        end

        def raise_unexpected_message_args_error(args_for_multiple_calls)
          @error_generator.raise_unexpected_message_args_error(self, args_for_multiple_calls, exception_source_id)
        end

        def raise_out_of_order_error
          @error_generator.raise_out_of_order_error(@message)
        end

        def description_for(verb)
          @error_generator.describe_expectation(
            verb, @message, @expected_received_count, @actual_received_count, expected_args
          )
        end

        private

        def perform(increment, may_exceed, parent_stub, args, block)
          args = [orig_object, *args] if yield_receiver_to_implementation_block?
          check_that_call_is_allowed(increment, may_exceed, args)

          if implementation.present?
            implementation.call(*args, &block)
          elsif parent_stub
            parent_stub.invoke(nil, *args, &block)
          end
        ensure
          increase_actual_received_count!(increment) if increment.positive?
        end

        def check_that_call_is_allowed(increment, may_exceed, args)
          excessive = negative? || (may_exceed && %i[exactly at_most].include?(@count_type) &&
                                    @actual_received_count == @expected_received_count)
          return unless excessive || ordered?

          failing do
            raise_count_error(@actual_received_count + increment, args) if excessive
            @order_group.handle_order_constraint(self)
          end
        end

        # Wording a failure inspects the object, which may call the very method that is mocked.
        # Such a call must neither count nor fail in turn.
        def failing
          @failing_in = Thread.__fast_rspec_current
          yield
        ensure
          @failing_in = nil
        end

        def failing_in_this_thread? = !@failing_in.nil? && @failing_in.equal?(Thread.__fast_rspec_current)

        def raise_count_error(actual_count, args, expected_from = nil)
          type = @count_type unless @count_type == :exactly
          @error_generator.raise_expectation_error(
            @message, @expected_received_count, @argument_list_matcher, actual_count, type, args,
            expected_from, exception_source_id
          )
        end

        # Lets `aggregate_failures` report an expectation that fails on every call once.
        def exception_source_id = @exception_source_id ||= "#{self.class.name} #{__id__}"

        def raise_already_invoked_error_if_necessary(calling_customization)
          return unless @actual_received_count.positive?

          error_generator.raise_already_invoked_error(message, calling_customization)
        end

        def constrain_count(type, count)
          raise '`count` is not supported with negative message expectations' if negative?

          @count_type = type
          @expected_received_count = count.is_a?(Numeric) ? count : COUNTS[count]
        end

        # Each of several consecutive answers is an expected call.
        def expect_at_least_as_many_calls_as(answers)
          return if ignoring_args? || (@expected_received_count.zero? && @count_type == :at_least)

          @expected_received_count = [@expected_received_count, answers.size].max
        end

        def reject_unsupported_use(method_name, block)
          raise "`#{method_name}` is not supported with negative message expectations" if negative?
          raise ArgumentError, "Implementation blocks aren't supported with `#{method_name}`" if block
        end

        def use_block(block)
          return unless block

          warn_about_stub_override if implementation.inner_action
          implementation.inner_action = block
        end

        def warn_about_stub_override
          RSpec.warning("You're overriding a previous stub implementation of `#{@message}`. " \
                        "Called from #{CallerFilter.first_non_rspec_line}.")
        end

        def wrap_original(method_name, block)
          if TestDouble === orig_object
            @error_generator.raise_only_valid_on_a_partial_double(method_name)
          else
            warn_about_stub_override if implementation.inner_action
            @implementation = AndWrapOriginalImplementation.new(@method_double.original_implementation_callable, block)
            @yield_receiver_to_implementation_block = false
          end
          nil
        end
      end

      include ImplementationDetails

      CALL_ORIGINAL = ->(original, *args, &block) { original.call(*args, &block) }.ruby2_keywords
      private_constant :CALL_ORIGINAL

      def and_return(first_value, *values, &block)
        raise_already_invoked_error_if_necessary(__method__)
        reject_unsupported_use(__method__, block)

        values = [first_value, *values]
        expect_at_least_as_many_calls_as(values)
        implementation.terminal_action = AndReturnImplementation.new(values)
        nil
      end

      def and_invoke(first_proc, *procs, &block)
        raise_already_invoked_error_if_necessary(__method__)
        reject_unsupported_use(__method__, block)

        procs = [first_proc, *procs]
        callable = procs.all? { |answer| answer.respond_to?(:call) }
        raise ArgumentError, 'Arguments to `and_invoke` must be callable.' unless callable

        expect_at_least_as_many_calls_as(procs)
        implementation.terminal_action = AndInvokeImplementation.new(procs)
        nil
      end

      def and_call_original
        wrap_original(__method__, CALL_ORIGINAL)
      end

      def and_wrap_original(&block)
        wrap_original(__method__, block)
      end

      # +options+: `cause:`, or what the exception's class takes.
      def and_raise(*args, **options)
        raise_already_invoked_error_if_necessary(__method__)
        implementation.terminal_action = proc { raise(*args, **options) }
        nil
      end

      def and_throw(*args)
        raise_already_invoked_error_if_necessary(__method__)
        implementation.terminal_action = proc { throw(*args) }
        nil
      end

      # Repeated calls add more yields. A block receives the object the yielded-to block will
      # run in, to set expectations on.
      def and_yield(*args)
        raise_already_invoked_error_if_necessary(__method__)
        yield @eval_context = Object.new if block_given?

        (@args_to_yield ||= []) << args
        implementation.initial_action = AndYieldImplementation.new(@args_to_yield, @eval_context, @error_generator)
        self
      end

      def exactly(count, &block)
        raise_already_invoked_error_if_necessary(__method__)
        use_block(block)
        constrain_count(:exactly, count)
        self
      end

      def at_least(count, &block)
        raise_already_invoked_error_if_necessary(__method__)
        constrain_count(:at_least, count)
        raise 'at_least(0) has been removed, use allow(...).to receive(:message) instead' if count == 0 # rubocop:disable Style/NumericPredicate -- may be a Symbol

        use_block(block)
        self
      end

      def at_most(count, &block)
        raise_already_invoked_error_if_necessary(__method__)
        use_block(block)
        constrain_count(:at_most, count)
        self
      end

      def times(&block)
        use_block(block)
        self
      end
      alias time times

      def never
        error_generator.raise_double_negation_error('expect(obj)') if negative?
        @expected_received_count = 0
        self
      end

      COUNTS.each do |name, count|
        define_method(name) do |&block|
          use_block(block)
          constrain_count(:exactly, count)
          self
        end
      end

      ruby2_keywords def with(*args, &block)
        raise_already_invoked_error_if_necessary(__method__)
        if args.empty?
          raise ArgumentError, '`with` must have at least one argument. Use `no_args` matcher to set ' \
                               'the expectation of receiving no arguments.'
        end

        use_block(block)
        @argument_list_matcher = ArgumentListMatcher.new(*args)
        self
      end

      def ordered(&block)
        if type == :stub
          RSpec.warning('`allow(...).to receive(..).ordered` is not supported and will ' \
                        'have no effect, use `and_return(*ordered_values)` instead.')
        end

        use_block(block)
        # Each of `exactly(n)` calls takes its own place in the order.
        (@expected_received_count - 1).times { @order_group.register(self) } if @count_type == :exactly && type != :stub
        @ordered = true
        self
      end

      def to_s
        args = error_generator.method_call_args_description(expected_args, '', '') { true }
        args = "(#{args})" unless args.start_with?('(')
        "#<#{self.class} #{error_generator.intro}.#{message}#{args}>"
      end
      alias inspect to_s
    end
  end
end
