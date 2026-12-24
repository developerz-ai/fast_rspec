# frozen_string_literal: true

require 'active_support/testing/parallelize_executor'
require 'fast_rspec/minitest/pool/settings'

module FastRspec
  module RailsTestCase
    # `parallelize(workers: 4)` keeps its meaning; the processes are our pool's.
    module Parallelize
      def parallelize(...)
        super
        MinitestPool.split_classes = true
        theirs = ::Minitest.parallel_executor
        # Threads were asked for: Minitest's executor is just that.
        return unless theirs.is_a?(::ActiveSupport::Testing::ParallelizeExecutor)
        return unless theirs.parallelize_with == :processes

        ::Minitest.parallel_executor = PoolExecutor.new(theirs)
      end
    end

    # Rails' executor decides whether the run is worth parallelizing and says so. Being one, it
    # also keeps ActiveSupport::Testing::Isolation from replacing it.
    class PoolExecutor < ::ActiveSupport::Testing::ParallelizeExecutor
      # What tests of `parallelize_me!` classes are handed to when they run in this process after
      # all. Rails promised them a process each, not that they could share one with others.
      class Inline
        attr_reader :size

        def initialize(size)
          @size = size
        end

        def start = nil
        def shutdown = nil

        def <<(job)
          klass, name, reporter = job
          reporter.synchronize { reporter.prerecord(klass, name) }
          reporter.synchronize { reporter.record(::Minitest.run_one_method(klass, name)) }
        end
      end

      def initialize(theirs)
        super(size: theirs.size, with: theirs.parallelize_with, threshold: theirs.threshold)
      end

      # How many workers there may be. A number that FastRspec was told goes before Rails', unless
      # that one asks for a serial run, as PARALLEL_WORKERS=1 does.
      def size
        configuration = FastRspec.configuration
        configuration.workers_forced? && super > 1 ? configuration.workers : super
      end

      # Called by our Minitest with the whole run.
      def run_suites(suites, reporter, options)
        configuration = FastRspec.configuration
        # Tests that were promised a process of their own may do anything to it. Without fork
        # they cannot have one, so they run one after another, as they do unparallelized.
        unless parallelized? && configuration.pool == :fork
          @serial = [suites, reporter, options]
          return suites.each { |suite| suite.run_suite(reporter, options) }
        end

        Isolation::Databases.schema_only = true
        # A run too short for workers would be on the test database itself. What is left in there
        # from another run no test must see, as none would with Rails.
        Isolation::Databases.rows? ? configuration.workers = size : configuration.limit_workers(size)
        get_ready(options)
        @pool = ::Minitest::Parallel::PoolExecutor.new(size)
        @pool.run_suites(suites, reporter, options)
        WorkerHooks.after_run
      end

      # Before anybody asks which classes may be divided.
      def get_ready(options)
        MinitestPool.transparent = line_filtering unless picked?(options)
      end

      def aftermath
        return @pool.aftermath if @pool

        note_failures(*@serial) if @serial
        []
      end

      private

      # Not if a single worker was asked for, as a run has it that a test starts in this very project. For a part
      # of the suite PartTimes does more than that.
      def note_failures(suites, reporter, options)
        return if FastRspec.configuration.workers < 2 || Runner::Partition.taken

        require 'fast_rspec/minitest/pool/planner'
        require 'fast_rspec/minitest/pool/serial_failures'
        units = MinitestPool::Planner.new(options).whole_units(suites)
        filtered = options.values_at(:include, :filter, :exclude).any?
        MinitestPool::SerialFailures.note(units, reporter, Runner::RuntimeLog.default, filtered: filtered)
      end

      # Rails runs each class its own way only to narrow the filter down to a line, as for
      # `rails test file:12`.
      def line_filtering
        return [] unless defined?(::Rails::LineFiltering)

        filtering = ::Rails::LineFiltering
        [filtering, *filtering.constants.map { |name| filtering.const_get(name) }]
      end

      def picked?(options)
        options.values_at(:include, :filter, :exclude).any? ||
          (defined?(::Rails::TestUnit::Runner) && ::Rails::TestUnit::Runner.filters.any? { |_file, lines| lines.any? })
      end

      # However few tests there are, as with PARALLEL_WORKERS: whoever names a number wants it.
      def should_parallelize? = super || (FastRspec.configuration.workers_forced? && many_workers?)

      # One of the processes that parallel_tests started is a worker already.
      def many_workers?
        super && (!FastRspec.configuration.divided? || FastRspec.configuration.workers_forced?)
      end

      def build_parallel_executor = Inline.new(size)
    end
  end
end
