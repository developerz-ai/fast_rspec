# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Stands in for the user's reporters inside a worker: keeps the results for the parent.
    class Collector < ::Minitest::CompositeReporter
      # Raised in the middle of a test to end the run, as an Interrupt is without a pool.
      class Stopped < Interrupt; end

      attr_reader :results, :running

      # Indexes of results without a prerecord: minitest-hooks reports a failed before_all that way.
      attr_reader :unannounced

      def initialize(reporter)
        super()
        @reporter = reporter
        @results = []
        @unannounced = []
      end

      # Asked only if a suite does: a reporter without one may be the first.
      def io = @reporter.io

      # `parallelize_me!` classes ask: their tests run here and now instead of on more threads.
      def inline? = true

      def prerecord(_klass, name)
        raise Stopped if @stopped

        @running = name
      end

      # The test may well rescue it, so the next one does not start either.
      def stop
        @stopped = true
        raise Stopped
      end

      def stopped? = @stopped ? true : false

      def record(result)
        @unannounced << @results.size unless @running
        @running = nil
        @results << result
      end

      def passed? = @results.all? { |result| result.passed? || result.skipped? }
    end
  end
end
