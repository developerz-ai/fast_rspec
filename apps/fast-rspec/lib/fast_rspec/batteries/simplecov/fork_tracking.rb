# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # `merge_subprocesses`: children the code under test makes with fork call SimpleCov.at_fork
      # first. Pool workers are not such children: WorkerCoverage has them, and needs to know when
      # the first one is made.
      module ForkTracking
        def self.install
          return if !Process.respond_to?(:_fork) || Process.singleton_class.include?(self)

          Process.singleton_class.prepend(self)
        end

        # Under every fork: Process.fork, Kernel#fork and IO.popen('-').
        def _fork
          WorkerCoverage.take_parent_counters if WorkerCoverage.pool_parent?
          return super if !track_children? || WorkerCoverage.pool_parent?

          ::SimpleCov.next_subprocess_serial!
          pid = super
          track_child if pid.zero?
          pid
        end

        private

        def track_children? = ::SimpleCov.coverage_running? && ::SimpleCov.enabled_for_subprocesses?

        def track_child
          ::SimpleCov.mark_forked_subprocess!
          ::SimpleCov.at_fork.call(Process.pid)
        end
      end
    end
  end
end
