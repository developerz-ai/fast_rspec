# frozen_string_literal: true

require 'fast_rspec/base'
require_relative 'parallel/pieces'
require_relative 'parallel/plan'
require_relative 'parallel/driver'

module RSpec
  module Core
    # Runs the loaded groups on several workers. Filters, focus and the global order have been
    # settled by then. Workers record what happens; the parent replays it to the formatters in
    # the order of a serial run, so that their output is the same.
    module Parallel
      # Names the units a reproduction command runs, in the order the worker ran them.
      SEQUENCE = 'FAST_RSPEC_SEQUENCE'
      SEPARATOR = '|'
      # Every `%` in the value starts one of these, so any file name comes back as it was.
      ESCAPES = { '%' => '%25', SEPARATOR => '%7C' }.freeze

      # Not loaded for a run that turns out to be better off in this process.
      FOR_WORKERS = %w[transfer result captured_output thread_output recorder worker_listeners replay
                       comparison].freeze

      class << self
        # Returns whether everything passed, or nil if running in this process is better.
        def run(example_groups, configuration, reporter)
          sequence = FastRspec::Runner.take_variable(SEQUENCE)
          return run_sequence(example_groups, sequence, configuration, reporter) if sequence

          @log = FastRspec::Runner::RuntimeLog.default
          plan = Plan.new(example_groups, FastRspec.configuration.workers, @log)
          driver = Driver.new(plan, configuration)
          scheduler = FastRspec::Runner::Scheduler.new(driver, @log, confirm: FastRspec.configuration.confirm_failures)
          pool = FastRspec::Runner.pool_for(driver, scheduler)
          return if pool.kind == :serial

          # Here, or every worker would do it.
          FOR_WORKERS.each { |name| require_relative "parallel/#{name}" }
          require 'zlib'
          Mocks.load_basics if defined?(Mocks.load_basics)
          @last_replay = Replay.new(plan, configuration, reporter)
          @last_pool = pool
          driver.run(@last_replay, scheduler, pool)
          @last_replay.passed?
        end

        # Runs the groups here, remembering how long they take: what `run` has declined, so that the next run
        # knows whether starting workers is worth it, or a part of a divided suite on a single core.
        def run_serially(example_groups, reporter)
          ledger = ledger_for(example_groups)
          stopwatch = FastRspec::Runner::Stopwatch.new
          passed = example_groups.each_with_index.map do |group, index|
            notes = FastRspec::Runner::Notes.new(first: index.zero?)
            examples = group.descendant_filtered_examples
            passed, seconds = stopwatch.time { take_notes(examples, notes) { group.run(reporter) } }
            ledger.add(log_group(group), examples.size, seconds, notes) if examples.any?
            passed
          end
          ledger.save
          passed.all?
        end

        def ledger_for(example_groups)
          sizes = example_groups.to_h { |group| [log_group(group), group.descendant_filtered_examples.size] }
          log = @log || FastRspec::Runner::RuntimeLog.default
          FastRspec::Runner::Ledger.new(log, sizes, filtered: filtered?(RSpec.configuration))
        end

        # What the runtime log files the group's examples under.
        def log_group(group)
          metadata = group.parent_groups.last.own_metadata
          FastRspec::Runner::Group.new(metadata[:rerun_file_path], metadata[:scoped_id])
        end

        # Whether only some examples were asked for. What the project always leaves out does not count.
        def filtered?(configuration) = !configuration.inclusion_filter.empty?

        # The block runs the examples and returns whether they passed.
        def take_notes(examples, notes)
          started = FastRspec::Clock.now
          yield.tap do |passed|
            notes.failed! unless passed
            notes.cut_short! if RSpec.world.wants_to_quit
            next if FastRspec::Clock.now - started < FastRspec::Runner::Notes::SLOW

            examples = examples.select { |example| example.execution_result.run_time }
            examples = examples.sort_by { |example| example.execution_result.started_at } if notes.opening
            examples.each { |example| notes.took(example.id, example.execution_result.run_time) }
          end
        end

        # What there is to say, to people, about the failures of the last run: on groups that passed
        # when they ran again, and on the first that failed. Two lists of lines.
        def take_aftermath
          replay = @last_replay
          verdicts = @last_pool&.verdicts
          passed = @sequence_passed
          @last_replay = @last_pool = @sequence_passed = nil
          aftermath = FastRspec::Runner::Aftermath
          return [[], passed ? [aftermath::PASSED] : []] unless verdicts

          repeat = ->(units) { "Reproduce: #{replay.reproduction_command(units)}" }
          [aftermath.clashes(verdicts, &repeat), first_failure(replay, verdicts, &repeat)]
        end

        # An example for people, who can run it by the first half.
        def label(example) = "#{example.location_rerun_argument} \"#{example.full_description}\""

        def sequence_variable(units)
          require 'shellwords'
          value = units.map { |unit| unit.id.gsub(/[%|]/, ESCAPES) }.join(SEPARATOR)
          "#{SEQUENCE}=#{Shellwords.escape(value)}"
        end

        # Forked workers would otherwise all draw the same numbers. Depends on the unit rather
        # than on the worker, so that the seed reproduces them.
        def seed_random_numbers(unit, seed, threads)
          seed ^= Zlib.crc32(unit.id)
          threads ? FastRspec::Batteries.seed_thread(seed) : srand(seed)
        end

        # Whether the unit has drawn any since. Then a run without its seed draws others.
        def drew_random_numbers?(unit, seed, threads)
          seed ^= Zlib.crc32(unit.id)
          source = threads ? (::Faker::Config.random if defined?(::Faker::Config)) : Random
          return false unless source.respond_to?(:seed) && source.seed == seed # or they are the suite's own

          source.rand(1 << 64) != Random.new(seed).rand(1 << 64)
        end

        private

        def first_failure(replay, verdicts, &)
          ran = replay.before_first_failure
          return [] unless ran

          FastRspec::Runner::Aftermath.first_failure(verdicts, ran, random: replay.random?(ran.last), &)
        end

        # Runs here, one after another and seeded alike, the units a worker ran.
        def run_sequence(example_groups, sequence, configuration, reporter)
          require 'zlib'
          units = Unit.named(example_groups, sequence.split(SEPARATOR).map { |id| id.gsub(/%25|%7C/, ESCAPES.invert) })
          threads = FastRspec.configuration.pool == :thread
          configuration.with_suite_hooks do
            open = []
            passed = units.map do |unit|
              enter(open, unit.enclosing_groups, reporter)
              seed_random_numbers(unit, configuration.seed, threads)
              unit.run(reporter) ? true : false
            end
            enter(open, [], reporter)
            @sequence_passed = passed.all?
          end
        end

        # Reports the ends and starts of groups between one unit and the next.
        def enter(open, groups, reporter)
          kept = open.zip(groups).take_while { |was, now| was.equal?(now) }.size
          reporter.example_group_finished(open.pop) while open.size > kept
          groups.drop(kept).each do |group|
            reporter.example_group_started(group)
            open << group
          end
        end
      end
    end
  end
end
