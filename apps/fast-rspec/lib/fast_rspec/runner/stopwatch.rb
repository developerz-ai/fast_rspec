# frozen_string_literal: true

module FastRspec
  module Runner
    # Times units. A process that has to wait for a CPU because the machine is busy takes longer
    # for reasons that say nothing about the unit; Linux knows how long that was. Counting it in, a
    # busy machine would make a trivial suite look worth more workers, and those make it busier.
    class Stopwatch
      # Nanoseconds of running and of waiting to run, of the thread that opens it.
      SCHEDULER = '/proc/thread-self/schedstat'

      def initialize
        @scheduler = File.open(SCHEDULER)
      rescue SystemCallError
        @scheduler = nil
      end

      # Returns what the block returns, and the seconds it took.
      def time
        waited = waiting
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        result = yield
        passed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        [result, [passed - (waiting - waited), 0.0].max]
      end

      private

      def waiting
        @scheduler ? @scheduler.pread(64, 0).split[1].to_i / 1e9 : 0.0
      rescue IOError, SystemCallError # there are tests that close every file they can find
        @scheduler = nil
        0.0
      end
    end
  end
end
