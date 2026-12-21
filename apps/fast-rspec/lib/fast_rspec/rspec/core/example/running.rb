# frozen_string_literal: true

module RSpec
  module Core
    class Example
      # @private
      # Runs the example in a fresh instance of its group; returns whether it did not fail.
      def run(example_group_instance, reporter)
        @example_group_instance = example_group_instance
        @reporter = reporter
        @singleton_configured = RSpec.configuration.configure_example(self)
        RSpec.current_example = self

        start(reporter)
        Pending.mark_pending!(self, pending) if pending?
        execute
        finish(reporter)
      ensure
        execution_result.ensure_timing_set(clock)
        RSpec.current_example = nil
      end

      # @private
      # The failure to report, whether or not it was expected.
      def display_exception
        @exception || execution_result.pending_exception
      end

      # @private
      def display_exception=(exception)
        if pending? && !exception.is_a?(Pending::PendingExampleFixedError)
          @exception = nil
          execution_result.pending_fixed = false
          execution_result.pending_exception = exception
        else
          @exception = exception
        end
      end

      # @private
      # Later failures (say, from an `after` hook) are added to the first instead of hiding it.
      def set_exception(exception) # rubocop:disable Naming/AccessorMethodName -- upstream's name
        return self.display_exception = exception unless display_exception

        unless display_exception.is_a?(MultipleExceptionError)
          self.display_exception = MultipleExceptionError.new(display_exception)
        end
        display_exception.add(exception)
      end

      # @private
      def set_aggregate_failures_exception(exception) # rubocop:disable Naming/AccessorMethodName -- upstream's name
        return set_exception(exception) unless display_exception

        aggregate = MultipleExceptionError::InterfaceTag.for(exception)
        aggregate.add(display_exception)
        self.display_exception = aggregate
      end

      # @private
      # For examples that never ran because a `before(:context)` hook failed.
      def fail_with_exception(reporter, exception)
        start(reporter)
        set_exception(exception)
        finish(reporter)
      end

      # @private
      def skip_with_exception(reporter, exception)
        start(reporter)
        Pending.mark_skipped!(self, exception.argument)
        finish(reporter)
      end

      private

      def execute
        if skipped?
          Pending.mark_pending!(self, skip)
        elsif !RSpec.configuration.dry_run?
          run_with_singleton_context_hooks
        end
      rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
        set_exception(e)
      ensure
        @example_group_instance = nil # results are kept for the whole run; the example's state need not be
      end

      # The group whose hooks apply. Giving every instance a singleton class would be slow, so
      # it has one only when the configuration added something for this example alone.
      def hooks_host
        @singleton_configured ? @example_group_instance.singleton_class : @example_group_class
      end

      def run_with_singleton_context_hooks
        return run_with_around_hooks unless @singleton_configured

        host = hooks_host
        begin
          host.run_before_context_hooks(@example_group_instance)
          run_with_around_hooks
        ensure
          host.run_after_context_hooks(@example_group_instance)
        end
      end

      def run_with_around_hooks
        RSpec.current_scope = :before_example_hook
        hooks_host.hooks.run_around(self) { run_with_example_hooks }
      rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
        set_exception(e)
      end

      def run_with_example_hooks
        run_before_example
        RSpec.current_scope = :example
        @example_group_instance.instance_exec(self, &@example_block)
        fail_because_pending_is_fixed if pending?
      rescue Pending::SkipDeclaredInExample
        nil # already marked as skipped
      rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
        set_exception(e)
      ensure
        RSpec.current_scope = :after_example_hook
        run_after_example
      end

      def fail_because_pending_is_fixed
        Pending.mark_fixed!(self)
        raise Pending::PendingExampleFixedError, 'Expected example to fail since it is pending, but it passed.',
              [location]
      end

      # Profilers prepend a method of this name.
      def run_before_example
        @example_group_instance.setup_mocks_for_rspec
        hooks_host.hooks.run_before(self)
      end

      def run_after_example
        assign_generated_description if defined?(::RSpec::Matchers)
        hooks_host.hooks.run_after(self)
        verify_mocks
      ensure
        @example_group_instance.teardown_mocks_for_rspec
      end

      # An example that has already failed would only add confusing follow-up errors.
      def verify_mocks
        @example_group_instance.verify_mocks_for_rspec if exception.nil? || execution_result.pending_fixed?
      rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
        set_exception(e)
      end

      def start(reporter)
        reporter.example_started(self)
        execution_result.started_at = clock.now
      end

      def finish(reporter)
        if @exception
          execution_result.exception = @exception
          record_finished(:failed, reporter)
          reporter.example_failed(self)
          false
        elsif execution_result.pending_message
          record_finished(:pending, reporter)
          reporter.example_pending(self)
          true
        else
          record_finished(:passed, reporter)
          reporter.example_passed(self)
          true
        end
      end

      def record_finished(status, reporter)
        execution_result.record_finished(status, clock.now)
        reporter.example_finished(self)
      end

      # `it { is_expected.to be_empty }` is named after the last matcher it used.
      def assign_generated_description
        if own_description.empty? && (generated = generate_description)
          metadata[:description] = generated
          metadata[:full_description] += generated
        end
      ensure
        RSpec::Matchers.clear_generated_description
      end

      def generate_description
        RSpec::Matchers.generated_description
      rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
        "#{location_description} (Got an error when generating description from matcher: " \
        "#{e.class}: #{e.message} -- #{e.backtrace.first})"
      end

      def location_description = "example at #{location}"
    end
  end
end
