# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Connects the plan to FastRspec::Runner; see there for when each method is called.
      class Driver
        # Things done to the whole process, which other threads would notice.
        PROCESS_WIDE = /
          \b(?:stub_const|hide_const|(?:allow|expect)_any_instance_of|as_stubbed_const|to_std(?:out|err)\w*)\b |
          \b(?:allow|expect)\(\s*(?:(?:::)?[A-Z] | described_class\b) |
          \bENV\[[^\]]+\]\s*= | \bENV\.(?:update|replace|delete|store)\b |
          \bDir\.chdir\b | \$std(?:out|err)\s*= | \b(?:travel(?:_to)?|freeze_time)\b | \bTimecop\.
        /x

        attr_writer :threads

        def initialize(plan, configuration, replay)
          @plan = plan
          @configuration = configuration
          @replay = replay
          @process_wide_files = {}
          @listeners = WorkerListeners.new(configuration)
        end

        def units = @plan.units
        def id(unit) = unit.id
        def weight(unit) = unit.examples.size

        # `exclusive: true` metadata, or a file that visibly changes global state.
        def exclusive?(unit)
          metadata = unit.group.own_metadata
          metadata.fetch(:exclusive) { browser?(unit.group) || process_wide?(metadata[:absolute_file_path]) }
        end

        def run
          # Workers' streams are files, so whether to use colors has to be settled here.
          @configuration.force(color_mode: @configuration.color_enabled? ? :on : :off)
          @reporter = @configuration.reporter
          @configuration.reporter_source = -> { Thread.current.thread_variable_get(:fast_rspec_reporter) || @fallback }
          @fallback = @reporter
          @threads ? run_units_on_threads : run_units
          reporting { @replay.finish }
        ensure
          @configuration.reporter_source = nil
        end

        # Threads share the process and thereby the suite hooks, see `run_units`.
        def boot(_worker_id) = @threads || start_suite

        def call(unit)
          recorder = @threads ? new_recorder : @recorder
          seed_random_numbers(unit)
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          events = recording(recorder) { recorder.record(unit) { run_unit(unit, recorder) } }
          seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          [(@before_suite unless @threads), events, seconds, @configuration.seed_used?]
        end

        # With threads the suite ends when all of them are done, see `run_units`.
        def shutdown
          recording(@recorder) { @configuration.run_after_suite_hooks } unless @threads
        end

        def result(unit, payload, worker)
          before_suite, events, seconds, seed_used = payload
          @configuration.ordering_registry.fetch(:random).used! if seed_used
          reporting do
            @replay.before_suite(before_suite) if before_suite
            @replay.add(unit, events, seconds, worker.history)
          end
          :stop if @replay.stopped?
        end

        # Without a unit the worker had finished its examples but not its `after(:suite)` hooks.
        def crashed(unit, reason, worker)
          return @replay.after_suite([Recorder.error_event("shutting down a worker\n#{reason}")]) unless unit

          reporting { @replay.add_crash(unit, reason, worker.history) }
        end

        def finished(payload, _worker)
          @replay.after_suite(payload) if payload
        end

        private

        # `exit` in an example would end the parent if this is one of its threads, and leave no
        # trace of the examples before it if this is a process.
        def run_unit(unit, recorder)
          unit.run(recorder)
        rescue SystemExit => e
          recorder.non_example_error("running #{unit.group.id}\nAn example called `exit(#{e.status})`.")
        end

        def run_units_on_threads
          ThreadOutput.install do |routers|
            @routers = routers
            run_units
          end
        end

        def start_suite
          @recorder = @fallback = new_recorder
          @before_suite = recording(@recorder) { @configuration.run_before_suite_hooks }
        end

        # What `before(:suite)` sets up, workers that are threads get copies of: rows in the
        # database, stubs, cleaning strategies. So it runs before any of them starts.
        def run_units
          reporting { @replay.before_suite(start_suite) } if @threads
          FastRspec::Runner.run(self)
          @replay.after_suite(recording(@recorder) { @configuration.run_after_suite_hooks }) if @threads
        rescue FastRspec::Runner::BootError => e
          @replay.stop!
          @replay.after_suite([Recorder.error_event("starting a worker\n#{e.message}")])
        rescue Interrupt # raised once the units under way have finished
          warn Core::Runner::INTERRUPT_MESSAGE
          @replay.stop!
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

        # Forked workers would otherwise all draw the same numbers. Depends on the unit rather
        # than on the worker, so that the seed reproduces them.
        def seed_random_numbers(unit)
          require 'zlib'
          seed = @configuration.seed ^ Zlib.crc32(unit.id)
          @threads ? FastRspec::Batteries.seed_thread(seed) : srand(seed)
        end

        # Capybara's sessions, and the server behind them, belong to the whole process.
        def browser?(group) = defined?(::Capybara::DSL) && group.include?(::Capybara::DSL)

        def process_wide?(file)
          @process_wide_files.fetch(file) do
            @process_wide_files[file] = File.file?(file) && PROCESS_WIDE.match?(File.read(file))
          end
        end
      end
    end
  end
end
