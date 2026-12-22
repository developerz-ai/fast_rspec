# frozen_string_literal: true

module FastRspec
  module Batteries
    # Everything here is ours; the public API lives in ::SimpleCov.
    module SimpleCov
      base = 'fast_rspec/batteries/simplecov'

      autoload :ConfigFiles,    "#{base}/config_files"
      autoload :CounterMerge,   "#{base}/counter_merge"
      autoload :Dsl,            "#{base}/dsl"
      autoload :ForkTracking,   "#{base}/fork_tracking"
      autoload :Measurement,    "#{base}/measurement"
      autoload :Wiring,         "#{base}/wiring"
      autoload :WorkerCoverage, "#{base}/worker_coverage"
    end
  end
end
