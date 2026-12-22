# frozen_string_literal: true

module SimpleCov
  module ExitCodes
    module ExitCodeHandling
      module_function

      # Reports the first limit that is not met and returns its exit code.
      def call(result, coverage_limits:)
        failing = coverage_checks(result, coverage_limits).find(&:failing?)
        return SUCCESS unless failing

        failing.report if ::SimpleCov.print_errors
        failing.exit_code
      end

      def coverage_checks(result, limits)
        [
          MinimumOverallCoverageCheck.new(result, limits.minimum_coverage),
          MinimumCoverageByFileCheck.new(result, limits.minimum_coverage_by_file,
                                         limits.minimum_coverage_by_file_overrides, baseline: limits.baseline),
          BaselineCheck.new(result, limits.baseline),
          MinimumCoverageByGroupCheck.new(result, limits.minimum_coverage_by_group),
          MaximumOverallCoverageCheck.new(result, limits.maximum_coverage),
          MaximumCoverageDropCheck.new(result, limits.maximum_coverage_drop),
          MaximumMissedCheck.new(result, limits.maximum_missed),
          MaximumMissedPerFileCheck.new(result, limits.maximum_missed_per_file,
                                        limits.maximum_missed_per_file_overrides, baseline: limits.baseline)
        ]
      end
    end
  end
end
