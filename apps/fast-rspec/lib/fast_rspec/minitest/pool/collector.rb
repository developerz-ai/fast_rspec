# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Stands in for the user's reporters inside a worker: keeps the results for the parent.
    class Collector < ::Minitest::CompositeReporter
      attr_reader :io, :results, :running

      # Indexes of results without a prerecord: minitest-hooks reports a failed before_all that way.
      attr_reader :unannounced

      def initialize(io)
        super()
        @io = io
        @results = []
        @unannounced = []
      end

      # `parallelize_me!` classes ask: their tests run here and now instead of on more threads.
      def inline? = true

      def prerecord(_klass, name)
        @running = name
      end

      def record(result)
        @unannounced << @results.size unless @running
        @running = nil
        @results << result
      end

      def passed? = @results.all? { |result| result.passed? || result.skipped? }
    end
  end
end
