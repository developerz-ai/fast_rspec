# frozen_string_literal: true

module Minitest
  module Parallel
    # Runs [klass, method_name, reporter] jobs on threads. Threads start with the first job, so
    # a run that never enqueues one forks from a single-threaded process.
    class Executor
      attr_reader :size

      def initialize(size)
        @size = size
        @queue = Thread::Queue.new
        @pool = []
      end

      def start
        @started = true
        spawn_threads unless @queue.empty?
      end

      def <<(job)
        spawn_threads if @started && !running?
        @queue << job
      end

      def shutdown
        return unless running?

        size.times { @queue << nil }
        @pool.each(&:join)
        @pool = []
      end

      private

      # Threads do not survive a fork: a forked child has to start its own.
      def running? = @pool.any? && @pid == Process.pid

      def spawn_threads
        @queue = Thread::Queue.new if @pid && @pid != Process.pid
        @pid = Process.pid
        @pool = Array.new(size) { Thread.new(@queue) { |queue| work(queue) } }
      end

      def work(queue)
        Thread.current.abort_on_exception = true
        while (job = queue.pop)
          klass, method_name, reporter = job
          reporter.synchronize { reporter.prerecord(klass, method_name) }
          result = Minitest.run_one_method(klass, method_name)
          reporter.synchronize { reporter.record(result) }
        end
      end
    end

    # The default executor. On top of running `parallelize_me!` jobs it can take over the whole
    # run: `Minitest.run` hands every suite to an executor that has `run_suites`. An executor
    # put in its place by the user or by Rails without that method gets upstream's behaviour.
    class PoolExecutor < Executor
      def run_suites(suites, reporter, options)
        require_relative 'pool/settings'
        config = FastRspec::MinitestPool.configuration
        if config.workers < 2 && !config.every_worker && !ENV['FAST_RSPEC_SEQUENCE']
          return run_here(suites, reporter, options)
        end

        require_relative 'pool/run'
        @run = FastRspec::MinitestPool::Run.new(suites, reporter, options)
        @run.call
      end

      # Lines about what failed, and how to repeat it.
      def aftermath = @run ? @run.aftermath : []

      private

      def run_here(suites, reporter, options)
        suites.each do |suite|
          suite.run_suite(reporter, options)
          break if FastRspec::MinitestPool.fail_fast && !reporter.passed?
        end
      end
    end

    def self.default_executor
      size = Integer(ENV['MT_CPU'] || legacy_thread_count || Etc.nprocessors)
      size = [size, FastRspec.configuration.workers].max unless ENV['MT_CPU']
      PoolExecutor.new(size) if size > 1
    end

    # minitest 5 read N; 6 dropped it because TestTask uses the same variable for names.
    def self.legacy_thread_count
      count = ENV['N'].to_i if Minitest.legacy_api?
      return unless count&.positive?

      warn 'DEPRECATED: use MT_CPU instead of N for parallel test runs'
      count
    end
    private_class_method :legacy_thread_count

    # Mixed in by `parallelize_me!`.
    module Test
      def _synchronize(&) = Minitest::Test.io_lock.synchronize(&)

      module ClassMethods
        def run_one_method(klass, method_name, reporter)
          return super if reporter.respond_to?(:inline?) # already on one of the pool's workers

          Minitest.parallel_executor << [klass, method_name, reporter]
        end

        def run_order = :parallel

        def test_order = :parallel
      end
    end
  end
end
