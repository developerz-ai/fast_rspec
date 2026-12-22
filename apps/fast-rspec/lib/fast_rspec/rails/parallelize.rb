# frozen_string_literal: true

require 'active_support/testing/parallelize_executor'

module FastRspec
  module RailsTestCase
    # `parallelize(workers: 4)` keeps its meaning; the processes are our pool's.
    module Parallelize
      def parallelize(...)
        super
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

      # Called by our Minitest with the whole run.
      def run_suites(suites, reporter, options)
        configuration = FastRspec.configuration
        # Tests that were promised a process of their own may do anything to it. Without fork
        # they cannot have one, so they run one after another, as they do unparallelized.
        unless parallelized? && configuration.pool == :fork
          return suites.each { |suite| suite.run_suite(reporter, options) }
        end

        configuration.workers = size unless configuration.workers_forced?
        @pool = ::Minitest::Parallel::PoolExecutor.new(size)
        @pool.run_suites(suites, reporter, options)
        WorkerHooks.after_run
      end

      def reproduction = @pool&.reproduction

      private

      def build_parallel_executor = Inline.new(size)
    end
  end
end
