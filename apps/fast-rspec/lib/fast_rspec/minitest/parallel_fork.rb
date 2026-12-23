# frozen_string_literal: true

require_relative '../minitest'
require_relative 'pool/settings'

# The API of the minitest-parallel_fork gem, on our own pool: its hooks, its NCPU, and its
# promise to run every test class in one process.
module Minitest
  class << self
    # Runs once in the parent, before any worker exists.
    def before_parallel_fork(&)
      FastRspec::Runner::Hooks.on(:before_fork, :minitest_parallel_fork) { |_workers| yield }
    end

    # Runs in each worker process before its first test, with the worker's number, from 0. Threads
    # share their connections and constants with the parent, so nothing is to be set up in them.
    def after_parallel_fork(_number = nil, &block)
      FastRspec::Isolation::ParallelizeSetup.after_parallel_fork = block
      FastRspec::MinitestPool.every_worker = true
      parent = Process.pid
      FastRspec::Runner::Hooks.on(:worker_boot, :minitest_parallel_fork) do |id|
        yield(id) unless Process.pid == parent
      end
    end

    # Runs in the parent when a worker died before it could report.
    def on_parallel_fork_marshal_failure(&block)
      FastRspec::MinitestPool.on_crash = block
    end

    # FAST_RSPEC_WORKERS goes before NCPU, and whoever counts the workers has to know.
    def parallel_fork_number
      config = FastRspec.configuration
      config.workers_forced? ? config.workers : (ENV['NCPU'] || 4).to_i
    end
  end

  # A machine with one core has no executor to start with.
  self.parallel_executor ||= Parallel::PoolExecutor.new(parallel_fork_number)
end

FastRspec::MinitestPool.whole_classes = true
FastRspec::MinitestPool.worker_count = -> { Minitest.parallel_fork_number }
