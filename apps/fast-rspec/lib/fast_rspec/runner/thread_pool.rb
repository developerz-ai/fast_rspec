# frozen_string_literal: true

module FastRspec
  module Runner
    # JRuby and TruffleRuby's pool: no GVL, so threads use every core, and one warm JIT serves
    # all of them. Units that touch process-global state run on the calling thread, one at a
    # time, once the worker threads are gone: such code tends to expect the main thread too.
    class ThreadPool
      # `verdicts` are those of the last run.
      attr_reader :size, :verdicts

      def initialize(size)
        @size = size
      end

      def run(driver, scheduler)
        Autoloads.settle!
        @verdicts = Verdicts.new(driver, scheduler)
        exclusive, shared = scheduler.divide
        without_nested_workers { ThreadCrew.new(size, @verdicts).run(shared, exclusive) }
      end

      private

      # As in a forked worker, for suites that tests run in a process of their own.
      def without_nested_workers
        before = ENV.fetch('FAST_RSPEC_WORKERS', nil)
        ENV['FAST_RSPEC_WORKERS'] = '1'
        yield
      ensure
        ENV['FAST_RSPEC_WORKERS'] = before
      end
    end
  end
end
