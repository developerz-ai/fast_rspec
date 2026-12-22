# frozen_string_literal: true

require_relative 'driver'
require_relative 'planner'
require_relative 'settings'
require_relative 'third_party'

module FastRspec
  # The bridge between Minitest and FastRspec::Runner. (Not FastRspec::Minitest: inside
  # FastRspec that would hide the real one.)
  module MinitestPool
    autoload :Reproduction, 'fast_rspec/minitest/pool/reproduction'

    # One whole `Minitest.run` on the worker pool.
    class Run
      # See Minitest::Parallel::Test.
      module Inline
        def inline? = true
      end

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
        planner = Planner.new(@options)
        return replay(planner.named(Reproduction.requested, suites)) if ENV['FAST_RSPEC_SEQUENCE']

        run_here(benchmarks)
        log = Runner::RuntimeLog.default
        @driver = Driver.new(planner.units(suites, @config.workers, log), @reporter, @options)
        begin
          @driver.run(@config, log)
        ensure
          @driver.sort_failures
        end
        raise Interrupt if @driver.interrupted?
      end

      # What there is to say about failures, in lines, once all has been reported.
      def aftermath
        return (@reporter.passed? ? [Reproduction::PASSED] : []) if @replayed

        [*clashes, *first_failure]
      end

      private

      def clashes
        verdicts = @driver&.verdicts
        return if verdicts.nil? || verdicts.clashes.empty?

        Runner::Aftermath.clashes(verdicts, reproduction(verdicts.clashes.first.ran))
      end

      def first_failure
        sequence = @driver&.failing_sequence
        return unless sequence

        [Runner::Aftermath.hint(@driver.verdicts, sequence.last, Reproduction::SERIAL), reproduction(sequence)]
      end

      def reproduction(units) = Reproduction.new(units.map(&:id), workers: @config.workers, options: @options).to_s

      def benchmark?(suite) = defined?(::Minitest::Benchmark) && suite <= ::Minitest::Benchmark

      def run_here(suites) = suites.each { |suite| suite.run_suite(@reporter, @options) }

      # As in the worker, `parallelize_me!` tests run inline: queued, they would run beside the
      # units after them.
      def replay(units)
        @replayed = true
        @reporter.extend(Inline)
        units.each { |unit| unit.run(@reporter, @options) }
      end
    end
  end
end
