# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/internals'

module FastRspec
  module Batteries
    module SimpleCov
      # FAST_RSPEC_COVERAGE=1: coverage without a line of setup. It has to begin before the app loads, which
      # is before anyone can know whether the test helper will call SimpleCov.start. So it begins
      # early, measuring everything, and a later `start` still decides what is reported and how. (Not COVERAGE=1, which
      # projects use as a switch of their own, some of them to start Ruby's Coverage themselves.)
      module Wiring
        OFF = ['', '0', 'false', 'no', 'off'].freeze

        module_function

        def applies? = !OFF.include?(ENV.fetch('FAST_RSPEC_COVERAGE', '').downcase)

        # True once something called SimpleCov.start: a .simplecov file or the test helper.
        def configured_by_user? = Measurement.configured?

        def install!
          require 'fast_rspec/batteries/simplecov'
          return if configured_by_user? || ::SimpleCov.running

          ::SimpleCov.running = true
          ::SimpleCov.pid = Process.pid
          Measurement.start_early
        end
      end
    end
  end
end
