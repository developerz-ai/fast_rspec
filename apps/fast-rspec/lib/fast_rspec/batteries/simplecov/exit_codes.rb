# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module ExitCodes
    SUCCESS = 0
    EXCEPTION = 1
    MINIMUM_COVERAGE = 2
    MAXIMUM_COVERAGE_DROP = 3
    MAXIMUM_COVERAGE = 4

    base = 'fast_rspec/batteries/simplecov/exit_codes'
    autoload :Check,            "#{base}/checks"
    autoload :ExitCodeHandling, "#{base}/exit_code_handling"
    %i[MinimumOverallCoverageCheck MaximumOverallCoverageCheck MinimumCoverageByFileCheck MinimumCoverageByGroupCheck
       MaximumCoverageDropCheck MaximumMissedCheck MaximumMissedPerFileCheck BaselineCheck].each do |name|
      autoload name, "#{base}/checks"
    end

    # Not `warn`, which says nothing under -W0.
    def self.print_error(message)
      $stderr.puts(message) # rubocop:disable Style/StderrPuts
    rescue IOError
      nil # closed by the suite
    end
  end
end
