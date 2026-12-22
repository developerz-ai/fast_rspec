# frozen_string_literal: true

require 'shellwords'
require 'fast_rspec/base'
require_relative 'parallel/plan'
require_relative 'parallel/transfer'
require_relative 'parallel/result'
require_relative 'parallel/captured_output'
require_relative 'parallel/thread_output'
require_relative 'parallel/recorder'
require_relative 'parallel/worker_listeners'
require_relative 'parallel/replay'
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

      class << self
        # Returns whether everything passed, or nil if running in this process is better.
        def run(example_groups, configuration, reporter)
          sequence = ENV.fetch(SEQUENCE, nil)
          return run_sequence(example_groups, sequence, configuration, reporter) if sequence

          plan = Plan.new(example_groups, FastRspec.configuration.workers)
          replay = Replay.new(plan, configuration, reporter)
          driver = Driver.new(plan, configuration, replay)
          pool = FastRspec::Runner.pool_for(driver)
          return if pool.is_a?(FastRspec::Runner::SerialPool)

          driver.threads = pool.is_a?(FastRspec::Runner::ThreadPool)
          @last_replay = replay
          driver.run
          replay.passed?
        end

        # Runs the groups here, remembering how long they take: that tells the next run
        # whether starting workers is worth it.
        def run_serially(example_groups, reporter)
          log = FastRspec::Runner::RuntimeLog.default
          passed = example_groups.map do |group|
            started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            group.run(reporter).tap do
              log.record(group.id, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
            end
          end.all?
          log.save
          passed
        end

        # A command for the examples that shared a process with the first failure, if any.
        def take_reproduction_command
          replay = @last_replay
          @last_replay = nil
          replay&.reproduction_command
        end

        def sequence_variable(units)
          value = units.map { |unit| unit.id.gsub(/[%|]/, ESCAPES) }.join(SEPARATOR)
          "#{SEQUENCE}=#{Shellwords.escape(value)}"
        end

        # Forked workers would otherwise all draw the same numbers. Depends on the unit rather
        # than on the worker, so that the seed reproduces them.
        def seed_random_numbers(unit, seed, threads)
          require 'zlib'
          seed ^= Zlib.crc32(unit.id)
          threads ? FastRspec::Batteries.seed_thread(seed) : srand(seed)
        end

        private

        # Runs here, one after another and seeded alike, the units a worker ran.
        def run_sequence(example_groups, sequence, configuration, reporter)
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
            passed.all?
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
