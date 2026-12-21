# frozen_string_literal: true

require_relative 'driver'
require_relative 'planner'
require_relative 'reproduction'
require_relative 'settings'
require_relative 'third_party'

module FastRspec
  # The bridge between Minitest and FastRspec::Runner. (Not FastRspec::Minitest: inside
  # FastRspec that would hide the real one.)
  module MinitestPool
    # One whole `Minitest.run` on the worker pool.
    class Run
      def initialize(suites, reporter, options)
        @suites = suites
        @reporter = reporter
        @options = options
        @config = MinitestPool.configuration
      end

      def call
        return run_here(@suites) if ThirdParty.needs_one_process?(@reporter)

        # Benchmarks measure; neighbours on every core would measure the neighbours.
        benchmarks, suites = @suites.partition { |suite| benchmark?(suite) }
        units = Planner.new(@options, @config.workers).units(suites)
        sequence = Reproduction.requested
        return replay(units, sequence) if sequence

        run_here(benchmarks)
        @driver = Driver.new(units, @reporter, @options)
        @driver.run(@config)
        raise Interrupt if @driver.interrupted?
      end

      def reproduction
        sequence = @driver&.failing_sequence
        Reproduction.new(sequence, workers: @config.workers, options: @options).to_s if sequence
      end

      private

      def benchmark?(suite) = defined?(::Minitest::Benchmark) && suite <= ::Minitest::Benchmark

      def run_here(suites) = suites.each { |suite| suite.run_suite(@reporter, @options) }

      def replay(units, sequence)
        by_id = units.to_h { |unit| [unit.id, unit] }
        sequence.each do |id|
          unit = by_id[id] || raise(Error, "nothing here is called #{id}; run the command as it was printed")
          unit.run(@reporter, @options)
        end
      end
    end
  end
end
