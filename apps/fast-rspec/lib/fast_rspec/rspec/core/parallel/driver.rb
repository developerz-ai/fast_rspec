# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Connects the plan to FastRspec::Runner; see there for when each method is called.
      class Driver
        # What a constant holds. What has just been made with it is nobody else's, nor is what a thread has.
        HELD = /
          (?<![\w.:@$])(?!Thread\.current\b)(?:(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*|described_class)
          (?:\.(?!new\b)\w+|\[[^\]\n]*\])*
        /x
        ASSIGNED = /\s*(?:\|\||<<|[-+|&])?=(?![=~>])/

        # Things done to the whole process, which other threads would notice. Two that change a setting and put
        # back what they found leave each other's value, for good. To compare a constant, or something made with
        # it, is not one of them; to expect it to receive a message is. $VERBOSE only makes for warnings.
        PROCESS_WIDE = /
          \b(?:stub_const|hide_const|(?:allow|expect)_any_instance_of|as_stubbed_const|to_std(?:out|err)\w*)\b |
          \ballow\(\s*(?:(?:::)?[A-Z] | described_class\b) |
          \bexpect\(\s*(?:(?:::)?[A-Z] | described_class\b)[^\n]*\s*\)
            \s*\.(?:to|not_to|to_not)[\s(]+(?:receive|have_received) |
          #{HELD}(?:(?<=[\w\]])\.\w+|\[[^\]\n]*\])#{ASSIGNED} |
          (?!RSpec\b)#{HELD}\.(?:configure|(?:instance|class)_variable_set|const_set|(?:class|module)_eval|class_exec|
            (?:define|undef|remove|alias)_method|define_singleton_method)\b |
          \bremove_const\b | \$(?!VERBOSE\b)[a-zA-Z_]\w*#{ASSIGNED} |
          \bENV\.(?:update|merge!|replace|delete(?:_if)?|store|clear|keep_if|(?:reject|select|filter)!)(?![\w?]) |
          \b(?:Dir\.chdir|FileUtils\.(?:cd|chdir)|(?:File|Process)\.umask)\b |
          (?:\$std(?:out|err)|\bSTD(?:OUT|ERR))\.reopen\b |
          \b(?:travel(?:_to)?|freeze_time)\b | \b(?:Timecop|ClimateControl)\. | \bThread\.list\b
        /x

        # In the table that `example_status_persistence_file_path` names.
        FAILED_ROW = /^(.+?) *\| #{Configuration::FAILED_STATUS} /

        def initialize(plan, configuration)
          @plan = plan
          @configuration = configuration
          @process_wide_files = {}
        end

        def units = @plan.units
        def id(unit) = unit.id
        def group(unit) = Parallel.log_group(unit.group)
        def weight(unit) = unit.examples.size
        def tests(unit) = unit.examples.map(&:id)
        def filtered? = Parallel.filtered?(@configuration)

        def random_order? = @configuration.ordering_registry.fetch(:global).is_a?(Ordering::Random)

        # By the file of `example_status_persistence_file_path`, if there is one.
        def failed_before?(unit)
          @failed_ids ||= read_failed_ids
          @failed_ids.any? && unit.examples.any? { |example| @failed_ids.include?(example.id) }
        end

        # `exclusive: true` on anything in it; with threads also a file that visibly changes global state.
        def exclusive?(unit)
          return true if unit.examples.any? { |example| example.tag(:exclusive) }
          return false unless @threads

          metadata = unit.group.own_metadata
          metadata.fetch(:exclusive) { browser?(unit.group) || process_wide?(metadata[:absolute_file_path]) }
        end

        def fail_fast? = @configuration.fail_fast ? true : false

        def run(replay, scheduler, pool)
          @replay = replay
          @listeners = WorkerListeners.new(@configuration)
          @threads = pool.kind == :thread
          # Workers' streams are files, so whether to use colors has to be settled here.
          @configuration.force(color_mode: @configuration.color_enabled? ? :on : :off)
          @reporter = @configuration.reporter
          @configuration.reporter_source = -> { Thread.current.thread_variable_get(:fast_rspec_reporter) || @fallback }
          @fallback = @reporter
          units = -> { FastRspec::Runner.run(self, scheduler, pool) }
          @threads ? run_on_threads(&units) : run_units(&units)
          reporting { @replay.finish }
        ensure
          @configuration.reporter_source = nil
        end

        # Threads share the process and thereby the suite hooks, see `run_units`.
        def boot(_worker_id)
          return if @threads

          error = start_suite.find { |event| Recorder.error?(event) }
          raise FastRspec::Runner::Unfit.new(error.last.strip, @before_suite) if error
        end

        # Suite hooks come before all examples: if they fail everywhere, nothing else has a chance.
        def unfit(payload)
          reporting { @replay.before_suite(payload) }
        end

        def call(unit, notes)
          recorder = @threads ? new_recorder : @recorder
          Parallel.seed_random_numbers(unit, @configuration.seed, @threads)
          # What a hook of the unit before has expected would name the first `it { … }` of this one.
          ::RSpec::Matchers.clear_generated_description if defined?(::RSpec::Matchers)
          started = FastRspec::Clock.now
          events = recording(recorder) do
            recorder.record(unit) { Parallel.take_notes(unit.examples, notes) { run_unit(unit, recorder) } }
          end
          seconds = FastRspec::Clock.now - started
          # An `after(:context)` may fail where all examples have passed.
          notes.failed! if events.any? { |event| Recorder.error?(event) }
          random = notes.failed? && Parallel.drew_random_numbers?(unit, @configuration.seed, @threads)
          [(@before_suite unless @threads), events, seconds, @configuration.seed_used?, random]
        end

        # With threads the suite ends when all of them are done, see `run_units`.
        def shutdown
          return if @threads

          recording(@recorder) do
            @configuration.run_after_suite_hooks
            @listeners.finish
          end
        end

        def result(unit, payload, worker)
          before_suite, events, seconds, seed_used, random = payload
          @configuration.ordering_registry.fetch(:random).used! if seed_used
          reporting do
            @replay.before_suite(before_suite) if before_suite
            @replay.random(unit) if random
            @replay.add(unit, events, seconds, worker.history)
          end
          :stop if @replay.stopped?
        end

        # Without a unit the worker had finished its examples but not its `after(:suite)` hooks.
        def crashed(unit, reason, worker)
          return @replay.after_suite([Recorder.error_event("shutting down a worker\n#{reason}")]) unless unit

          reporting { @replay.add_crash(unit, reason, worker.history) }
        end

        # What will come `soon` is in time to be reported in its place. Otherwise the groups around it may start now,
        # and what the suite hooks have said comes before those.
        def held(unit, payload, soon)
          return if soon

          reporting do
            @replay.before_suite(payload.first) if payload&.first
            @replay.postpone(unit)
          end
          nil
        end

        def compare(unit, (_suite, events), (suite_again, events_again, *rest))
          comparison = Comparison.new(unit, events, events_again)
          [[suite_again, comparison.events, *rest], comparison.failed?, comparison.cleared, !comparison.came_to_all?]
        end

        def finished(payload, _worker)
          @replay.after_suite(payload) if payload
        end

        # Its id, as a name may have to be made, and that is not for another thread to do.
        def test_on(thread) = thread.thread_variable_get(:__rspec)&.fetch(:current_example, nil)&.id

        def stop_early = @recorder.interrupt

        # The run ends once this example has been reported.
        def signalled = Core::Runner.handle_interrupt

        # What a failed expectation raises. A suite may have those of another library, and then not load ours.
        def assertions
          [(::RSpec::Expectations::ExpectationNotMetError if defined?(::RSpec::Expectations::ExpectationNotMetError)),
           (::RSpec::Mocks::MockExpectationError if defined?(::RSpec::Mocks::MockExpectationError))].compact
        end

        def heeds_exit_status? = true

        # A directory that a helper makes while it loads is there once for all workers, and each has the hook that
        # deletes it.
        def cleans_up_last? = @configuration.after_suite_hooks?

        def interrupted
          @recorder.interrupt if @threads
          $stderr.puts(Core::Runner::INTERRUPT_MESSAGE) # rubocop:disable Style/StderrPuts -- see FastRspec::Runner.say
        end

        private

        # `last_run_statuses` would parse the row of every example, for a few of them.
        def read_failed_ids
          path = @configuration.example_status_persistence_file_path
          return ::Set.new unless path && File.file?(path)

          File.read(path).scan(FAILED_ROW).flatten.to_set
        rescue SystemCallError
          ::Set.new # which file cannot be read, the run says when it cannot write it either
        end

        # `exit` in an example would end the parent if this is one of its threads, and leave no
        # trace of the examples before it if this is a process.
        def run_unit(unit, recorder)
          unit.run(recorder)
        rescue SystemExit => e
          raise if Process.pid != @pid # a process that the example forked

          example = recorder.running&.then { |index| unit.examples[index] }
          who = example ? "The example #{Parallel.label(example)}" : 'A hook of the group'
          recorder.non_example_error("running #{unit.group.id}\n#{who} called `exit(#{e.status})`.")
          false
        end

        def run_on_threads(&)
          ThreadOutput.install do |routers|
            @routers = routers
            run_units(&)
          end
        end

        def start_suite
          @pid = Process.pid
          @recorder = @fallback = new_recorder
          @before_suite = recording(@recorder) do
            next @configuration.run_before_suite_hooks if @threads

            @listeners.adopt_formatters { @configuration.run_before_suite_hooks }
          end
        end

        # What `before(:suite)` sets up, workers that are threads get copies of: rows in the
        # database, stubs, cleaning strategies. So it runs before any of them starts.
        def run_units
          reporting { @replay.before_suite(start_suite) } if @threads
          yield
          end_suite
        rescue FastRspec::Runner::BootError => e
          give_up("starting a worker\n#{e.message}")
        rescue Interrupt # raised once the units under way have come to an end
          @replay.interrupt!
          end_suite
        rescue SignalException # SIGTERM, most likely a time limit: what is known by now has to come out
          @replay.interrupt!
          end_suite
          reporting { @replay.finish }
          raise
        rescue StandardError => e # a formatter's, say. The summary must not look like that of a whole run
          give_up("reporting the results\n#{e.class}: #{e.message}")
          reporting { @replay.finish }
          raise
        end

        def give_up(problem)
          @replay.stop!
          @replay.after_suite([Recorder.error_event(problem)])
          end_suite
        end

        # However the run ends: servers that `before(:suite)` has started are not to outlive it.
        def end_suite
          return if !@threads || @suite_ended

          @suite_ended = true
          @replay.after_suite(recording(@recorder) { @configuration.run_after_suite_hooks })
        end

        def new_recorder
          output = @threads ? CapturedThreadOutput.new(@routers) : CapturedOutput.new
          Recorder.new(@configuration, output, @listeners, transfer: !@threads)
        end

        # Returns the events that the block caused.
        def recording(recorder, &)
          recorder.events { in_place_of_reporter(recorder, &) }
        end

        # With threads this may be the thread that has just run examples.
        def reporting(&) = in_place_of_reporter(@reporter, &)

        def in_place_of_reporter(reporter)
          Thread.current.thread_variable_set(:fast_rspec_reporter, reporter)
          yield
        ensure
          Thread.current.thread_variable_set(:fast_rspec_reporter, nil)
        end

        # Capybara's sessions, and the server behind them, belong to the whole process.
        def browser?(group) = defined?(::Capybara::DSL) && group.include?(::Capybara::DSL)

        def process_wide?(file)
          @process_wide_files.fetch(file) do
            @process_wide_files[file] = File.file?(file) && PROCESS_WIDE.match?(File.read(file, encoding: Encoding::BINARY))
          end
        end
      end
    end
  end
end
