# frozen_string_literal: true

require 'active_support/testing/parallelization'

module FastRspec
  module RailsTestCase
    # `parallelize_before_fork`, `parallelize_setup` and `parallelize_teardown`, in our workers.
    # They run whether or not the suite called `parallelize`: it is parallel either way.
    module WorkerHooks
      REGISTRY = ::ActiveSupport::Testing::Parallelization

      # Reports a failed setup with every test of the worker, as Rails does: any of them may
      # have failed because of it, and none of them can be trusted.
      module SetupFailure
        class << self
          attr_accessor :error
        end

        def run
          super.tap { |result| result.failures.unshift(::Minitest::UnexpectedError.new(SetupFailure.error)) }
        end
      end

      module_function

      def install!
        Runner::Hooks.on(:before_fork, :parallelize) { before_fork }
        Runner::Hooks.on(:worker_boot, :parallelize) { |id| enter_worker(id) unless Isolation.threads? }
        Runner::Hooks.on(:worker_exit, :parallelize) { |id| leave_worker(id) unless Isolation.threads? }
      end

      # Since 8.1 Rails calls the teardown blocks a last time once the workers are gone.
      def after_run
        return unless @forked && REGISTRY.respond_to?(:before_fork_hooks)

        keep_coverage_running { REGISTRY.run_cleanup_hooks.each(&:call) }
      end

      # The blocks call `SimpleCov.result` for the workers. Here that would count as the report.
      def keep_coverage_running
        running = defined?(::SimpleCov) && ::SimpleCov.running
        yield
      ensure
        ::SimpleCov.running = running if running
      end
      private_class_method :keep_coverage_running

      # New in Rails 8.1.
      def before_fork
        @forked = true
        REGISTRY.before_fork_hooks.each(&:call) if REGISTRY.respond_to?(:before_fork_hooks)
      end
      private_class_method :before_fork

      def enter_worker(id)
        test_case = ::ActiveSupport::TestCase
        test_case.parallel_worker_id = id if test_case.respond_to?(:parallel_worker_id=)
        REGISTRY.after_fork_hooks.each { |hook| hook.call(id) unless replaced?(hook) }
      rescue StandardError => e
        SetupFailure.error = e
        ::Minitest::Test.prepend(SetupFailure)
      end
      private_class_method :enter_worker

      def leave_worker(id) = REGISTRY.run_cleanup_hooks.each { |hook| hook.call(id) }
      private_class_method :leave_worker

      # Keep Rails' stock hooks for resources we did not take responsibility for.
      def replaced?(hook)
        path, = hook.source_location
        setup = Isolation::ParallelizeSetup
        (setup.rails_database_hook?(path) && Isolation::Databases.active?) ||
          (setup.rails_storage_hook?(path) && Isolation::Storage.active?)
      end
      private_class_method :replaced?
    end
  end
end
