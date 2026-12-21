# frozen_string_literal: true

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
      class << self
        # Returns whether everything passed, or nil if running in this process is better.
        def run(example_groups, configuration, reporter)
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
      end
    end
  end
end
