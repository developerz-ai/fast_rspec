# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # `enable_for_subprocesses`: children the code under test makes with Process.fork call
      # SimpleCov.at_fork first. Pool workers are not such children: WorkerCoverage has them, and
      # needs to know when the first one is made.
      module ForkTracking
        def self.install
          return if !Process.respond_to?(:fork) || Process.singleton_class.include?(self)

          Process.singleton_class.prepend(self)
        end

        def fork(&block)
          WorkerCoverage.take_parent_counters if WorkerCoverage.pool_parent?
          return super if !track_children? || WorkerCoverage.pool_parent?
          return super { track_child(&block) } if block

          pid = super
          track_child unless pid
          pid
        end

        private

        def track_children? = ::SimpleCov.running && ::SimpleCov.enabled_for_subprocesses?

        def track_child
          ::SimpleCov.at_fork.call(Process.pid)
          yield if block_given?
        end
      end
    end
  end
end
