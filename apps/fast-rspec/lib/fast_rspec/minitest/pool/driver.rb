# frozen_string_literal: true

require_relative 'collector'
require_relative 'comparison'
require_relative 'packet'
require_relative 'serial_failures'
require_relative 'settings'
require_relative 'third_party'

module FastRspec
  module MinitestPool
    # Minitest's side of the FastRspec::Runner contract.
    class Driver
      attr_reader :units

      # The units the first failing worker had run, the failing one last.
      attr_reader :failing_sequence

      # Stands in for a test class when a worker dies outside of any test.
      Worker = Struct.new(:name)

      def initialize(units, reporter, options)
        @units = units
        @reporter = reporter
        @options = options
        @test_hooks = ThirdParty::TestHooks.find
        @positions = {}.compare_by_identity
        @again = {}.compare_by_identity
      end

      def run(config, log)
        scheduler = Runner::Scheduler.new(self, log, confirm: config.confirm_failures)
        @pool = Runner.pool_for(self, scheduler, config)
        @threads = @pool.kind == :thread
        @beside_tests = @pool.kind == :fork ? ThirdParty.move_to_workers(@reporter) : []
        Runner::Hooks.on(:each_fork, :minitest) do
          @inherited = ::Minitest.send(:count_after_run_hooks) unless Runner.worker_id
        end
        Runner.run(self, scheduler, @pool)
      ensure
        @test_hooks&.restore
      end

      # What became of the units that failed; nil after a serial run.
      def verdicts = @pool&.verdicts

      def interrupted? = @interrupted

      def id(unit) = unit.id
      def group(unit) = unit.group
      # A class that runs itself its own way may have no tests we know of.
      def weight(unit) = [unit.names.size, 1].max
      def tests(unit) = unit.names
      def filtered? = @options.values_at(:include, :filter, :exclude).any?

      # Classes are always shuffled.
      def random_order? = true

      # Only the runtime log knows.
      def failed_before?(_unit) = false

      # `parallelize_me!` is the only way a Minitest suite says that its tests share a process
      # with others. Without it a test may stub Time, capture $stdout or set ENV unannounced.
      def exclusive?(unit)
        return false unless @threads

        !(unit.klass <= ::Minitest::Parallel::Test) || !%i[random parallel].include?(unit.klass.run_order)
      end

      # The option is Rails' and minitest-fail-fast's.
      def fail_fast? = MinitestPool.fail_fast || @options[:fail_fast] ? true : false

      # No worker id: a serial run. Then the user's reporters are right here, and hear about each
      # test as it happens, in upstream's order.
      def boot(worker_id)
        @serial = worker_id.nil?
        @pid = Process.pid
        @test_hooks&.silence unless @serial
      end

      def call(unit, notes)
        # Slices only make sense between workers.
        return run_here(unit, notes) if @serial

        collector = @collecting = Collector.new(@reporter)
        Thread.current.thread_variable_set(:fast_rspec_collector, collector)
        collect(unit, collector)
        @collecting = nil
        notes.cut_short! if collector.stopped?
        collector.results.each do |result|
          take_note(result, notes)
          # Of a test that runs again they hear both times. For Buildkite these are two executions, and that
          # one failed and one passed is how it finds flaky tests.
          @beside_tests.each { |reporter| reporter.record(result) }
        end
        Packet.dump(collector.results, collector.unannounced, unit.names)
      end

      def test_on(thread) = thread.thread_variable_get(:fast_rspec_collector)&.running

      def stop_early = @collecting&.stop

      # Upstream has no handler, so a test can rescue it.
      def signalled = raise(Interrupt, '')

      # What a failed expectation raises.
      def assertions = [::Minitest::Assertion]

      # The handler that `autorun` has registered before them comes last, and has its own.
      def heeds_exit_status? = false

      # Hooks from before the fork are the parent's to run.
      def cleans_up_last? = false

      # Threads leave the hooks to the process they are in.
      def shutdown
        @beside_tests.each(&:report)
        ::Minitest.send(:run_after_run_hooks, inherited: @inherited) if @inherited
        nil
      end

      def finished(_payload, _worker); end

      # If something else than its tests has failed, or one has no result, the whole class runs again.
      def held(unit, payload, _soon)
        results = payload ? Packet.load(payload, unit.names).first : []
        return if results.map(&:name).sort != unit.names.sort || MinitestPool.runs_itself?(unit.klass)

        @again[unit] = suspects(unit, results.select { |result| failed?(result) }.map(&:name))
        names = @again[unit].to_set
        results.sum { |result| names.include?(result.name) ? result.time.to_f : 0.0 }
      end

      def compare(unit, first, second)
        comparison = Comparison.new(unit, first, second)
        [comparison.packet, comparison.failed?, comparison.cleared]
      end

      # Upstream says nothing before the end.
      def interrupted; end

      def result(unit, payload, worker)
        return :stop if @interrupted
        return (:stop if MinitestPool.fail_fast && !@reporter.passed?) if @serial

        report(unit, *Packet.load(payload, unit.names), worker)
      end

      def crashed(unit, reason, worker)
        return if @interrupted

        MinitestPool.on_crash&.call
        error = RuntimeError.new("result not reported: #{reason}")
        error.set_backtrace([])
        return report_worker_death(error, worker) unless unit

        report(unit, unit.names.map { |name| failed_result(unit.klass, name, error) }, [], worker)
      end

      # Classes come in as they are done, those that ran again last. What is listed at the end is in
      # the order of a serial run.
      def sort_failures
        order = @units.each_with_index.with_object({}.compare_by_identity) { |(unit, index), all| all[unit] = index }
        @reporter.reporters.grep(::Minitest::StatisticsReporter).each do |reporter|
          reporter.results.sort_by!.with_index { |result, index| [order.fetch(@positions[result], order.size), index] }
        end
      end

      def log_failures(log) = @serial && SerialFailures.note(@units, @reporter, log, filtered: filtered?)

      private

      # Rails deals out single tests, so there what has failed needs none of its class. Elsewhere a test
      # before it may be the reason, but none after it.
      def suspects(unit, failed)
        return failed if MinitestPool.single_tests?(unit.klass)

        failed = failed.to_set
        unit.names.take(unit.names.rindex { |name| failed.include?(name) } + 1)
      end

      def failed?(result) = !result.passed? && !result.skipped?

      def run_here(unit, notes)
        notes.cut_short! if queued?(unit.klass) # nobody can tell yet how long it will take
        unit.klass.run_suite(@reporter, @options) if unit.leading
        nil
      end

      # Whether its tests only wait for Minitest's threads when the class has run. Rails' executor has none.
      def queued?(klass)
        klass <= ::Minitest::Parallel::Test && ::Minitest.parallel_executor.is_a?(::Minitest::Parallel::Executor)
      end

      # Upstream lets SystemExit, signals and errors outside of tests end the run. Here that
      # would take only this worker down, and its results with it: they fail the test instead.
      def collect(unit, collector)
        remaining = @again[unit]
        begin
          remaining ? unit.run(collector, @options, only: remaining) : unit.run(collector, @options)
        rescue Collector::Stopped
          nil # what has been collected is the result
        rescue Exception => e # rubocop:disable Lint/RescueException
          raise if Process.pid != @pid || ends_all_threads?(e) # the former in a process that the test forked

          culprit = collector.running
          remaining = (@again[unit] || unit.names) - collector.results.map(&:name) - [culprit]
          blame(collector, unit.klass, culprit ? [culprit] : remaining, e)
          retry if culprit && remaining.any?
        end
      end

      # A SIGTERM is for the process, and raised in the main thread, whatever that is running.
      def ends_all_threads?(error) = @threads && error.instance_of?(SignalException) && Thread.current == Thread.main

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

      def take_note(result, notes)
        notes.failed! if failed?(result)
        notes.took(result.name, result.time) if result.time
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
          @positions[result] = unit unless result.passed?
          @failing_sequence ||= worker.history.dup if failed?(result)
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
