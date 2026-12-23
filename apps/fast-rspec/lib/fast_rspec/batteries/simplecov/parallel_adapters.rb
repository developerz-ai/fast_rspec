# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # How to find out about the other processes of a parallel test runner that is not ours. Register
  # an object with these methods to support another one.
  module ParallelAdapters
    class << self
      def adapters = @adapters ||= [ParallelTestsAdapter, GenericAdapter]

      def register(adapter)
        reset_current!
        adapters.unshift(adapter) unless adapters.include?(adapter)
        adapter
      end

      # nil when this is no parallel run.
      def current
        return @current if defined?(@current)

        @current = adapters.find(&:active?)
      end

      def reset_current!
        remove_instance_variable(:@current) if defined?(@current)
      end
    end

    class Base
      class << self
        def active? = false

        # The one that waits for the others and reports.
        def first_worker? = true

        def wait_for_siblings; end

        # Whether wait_for_siblings knows when the others are done.
        def native_wait? = false

        def expected_worker_count = 1

        private

        def forced_off? = ::SimpleCov.parallel_tests == false

        def group_count = [ENV.fetch('PARALLEL_TEST_GROUPS', '').to_i, 1].max
      end
    end

    # grosser/parallel_tests.
    class ParallelTestsAdapter < Base
      class << self
        def active?
          return false if forced_off?

          load_gem
          !defined?(::ParallelTests).nil? && native_wait?
        end

        def first_worker? = ::ParallelTests.first_process?

        def wait_for_siblings
          ::ParallelTests.wait_for_other_processes_to_finish if native_wait?
        end

        def native_wait? = ENV.key?('TEST_ENV_NUMBER') && ENV.key?('PARALLEL_PID_FILE')

        def expected_worker_count = group_count

        private

        def load_gem
          return if defined?(::ParallelTests)

          expected = ENV.key?('TEST_ENV_NUMBER') && ENV.key?('PARALLEL_TEST_GROUPS')
          require 'parallel_tests' if ::SimpleCov.parallel_tests || expected
        rescue LoadError
          nil # other tools and CI scripts set these variables too
        end
      end
    end

    # Any runner that numbers its workers the same way.
    class GenericAdapter < Base
      class << self
        # `_sys` is parallel_tests' name for the unsuffixed project, i.e. this suite itself, not a
        # worker whose report another process waits for.
        def active? = !forced_off? && ENV.key?('TEST_ENV_NUMBER') && worker_number?

        def first_worker? = ['', '1'].include?(ENV.fetch('TEST_ENV_NUMBER', nil))

        def worker_number? = ENV.fetch('TEST_ENV_NUMBER', '').match?(/\A\d*\z/)

        def expected_worker_count = group_count
      end
    end
  end
end
