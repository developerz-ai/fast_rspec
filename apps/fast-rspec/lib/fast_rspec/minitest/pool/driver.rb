# frozen_string_literal: true

require_relative 'collector'
require_relative 'packet'
require_relative 'settings'
require_relative 'third_party'

module FastRspec
  module MinitestPool
    # Minitest's side of the FastRspec::Runner contract.
    class Driver
      attr_reader :units

      # Ids of the units the first failing worker had run, the failing one last.
      attr_reader :failing_sequence

      # Stands in for a test class when a worker dies outside of any test.
      Worker = Struct.new(:name)

      def initialize(units, reporter, options)
        @units = units
        @reporter = reporter
        @options = options
        @test_hooks = ThirdParty::TestHooks.find
      end

      def run(config)
        Runner.run(self, config: config)
      ensure
        @test_hooks&.restore
      end

      def interrupted? = @interrupted

      def id(unit) = "minitest #{unit.id}"

      def weight(unit) = unit.names.size

      # `parallelize_me!` is the only way a Minitest suite says that its tests share a process
      # with others. Without it a test may stub Time, capture $stdout or set ENV unannounced.
      def exclusive?(unit)
        !(unit.klass <= ::Minitest::Parallel::Test) || !%i[random parallel].include?(unit.klass.run_order)
      end

      # No worker id: a serial run. Then the user's reporters are right here, and hear about each
      # test as it happens, in upstream's order.
      def boot(worker_id)
        @serial = worker_id.nil?
        @test_hooks&.silence unless @serial
      end

      def call(unit)
        return Packet.dump(*collect(unit)) unless @serial

        # Slices only make sense between workers.
        unit.klass.run_suite(@reporter, @options) if unit.leading
        nil
      end

      def shutdown; end

      def finished(_payload, _worker); end

      def result(unit, payload, worker)
        return :stop if @interrupted
        return (:stop if MinitestPool.fail_fast && !@reporter.passed?) if @serial

        report(unit, *Packet.load(payload), worker)
      end

      def crashed(unit, reason, worker)
        return if @interrupted

        MinitestPool.on_crash&.call
        error = RuntimeError.new("result not reported: #{reason}")
        error.set_backtrace([])
        return report_worker_death(error, worker) unless unit

        report(unit, unit.names.map { |name| failed_result(unit.klass, name, error) }, [], worker)
      end

      private

      # Upstream lets SystemExit, signals and errors outside of tests end the run. Here that
      # would take only this worker down, and its results with it: they fail the test instead.
      def collect(unit)
        collector = Collector.new(@reporter.io)
        remaining = nil
        begin
          remaining ? unit.run(collector, @options, only: remaining) : unit.run(collector, @options)
        rescue Exception => e # rubocop:disable Lint/RescueException
          culprit = collector.running
          remaining = unit.names - collector.results.map(&:name) - [culprit]
          blame(collector, unit.klass, culprit ? [culprit] : remaining, e)
          retry if culprit && remaining.any?
        end
        [collector.results, collector.unannounced]
      end

      # Once every test has reported, what raised is the class's own, minitest-hooks' after_all say.
      def blame(collector, klass, names, error)
        return collector.record(failed_result(klass, 'run_suite', error)) if names.empty?

        names.each do |name|
          collector.prerecord(klass, name)
          collector.record(failed_result(klass, name, error))
        end
      end

      # Without an instance: `new` may count on what a run of the class sets up first.
      def failed_result(klass, name, error)
        place = klass.instance_method(name).source_location if klass.method_defined?(name)
        ::Minitest::Result.new(name).tap do |result|
          result.klass = klass.name
          result.source_location = place || ['unknown', -1]
          result.time = 0.0
          result.failures << ::Minitest::UnexpectedError.new(error)
        end
      end

      def report_worker_death(error, worker)
        result = ::Minitest::Result.new('shutdown')
        result.klass = "FastRspec worker #{worker.id}"
        result.source_location = ['unknown', -1]
        result.time = 0.0
        result.failures << ::Minitest::UnexpectedError.new(error)
        record(Worker.new(result.klass), result)
        nil
      end

      def record(klass, result, announce: true)
        @reporter.synchronize do
          if announce
            @reporter.prerecord(klass, result.name)
            @test_hooks&.call(klass, result) if klass.is_a?(Class)
          end
          @reporter.record(result)
        end
      end

      # A reporter stops the run by raising Interrupt, as `rails test --fail-fast` does.
      def report(unit, results, unannounced, worker)
        results.each_with_index do |result, index|
          @failing_sequence ||= worker.history.map(&:id) unless result.passed? || result.skipped?
          record(unit.klass, result, announce: !unannounced.include?(index))
        end
        :stop if MinitestPool.fail_fast && @failing_sequence
      rescue Interrupt
        @interrupted = true
        :stop
      end
    end
  end
end
