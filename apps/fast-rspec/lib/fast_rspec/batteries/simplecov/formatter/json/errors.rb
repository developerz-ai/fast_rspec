# frozen_string_literal: true

module SimpleCov
  module Formatter
    class JSONFormatter
      # The limits a result does not meet: setting => (file or group =>) criterion => what was
      # wanted and what is.
      class Errors
        KEYS = { line: :lines, branch: :branches, method: :methods }.freeze
        private_constant :KEYS

        def initialize(result)
          @result = result
          @errors = {}
        end

        def to_h
          @errors = {}
          overall_limits
          file_limits
          @errors
        end

        private

        def overall_limits
          violations = CoverageViolations
          config = ::SimpleCov
          add(:minimum_coverage, violations.minimum_overall(@result, config.minimum_coverage))
          add(:minimum_coverage_by_group, violations.minimum_by_group(@result, config.minimum_coverage_by_group),
              :group_name)
          add(:maximum_coverage, violations.maximum_overall(@result, config.maximum_coverage))
          add(:maximum_coverage_drop, violations.maximum_drop(@result, config.maximum_coverage_drop))
          add(:maximum_missed, violations.maximum_missed(@result, config.maximum_missed))
        end

        def file_limits
          config = ::SimpleCov
          baseline = config.baseline
          add(:minimum_coverage_by_file,
              CoverageViolations.minimum_by_file(@result, config.minimum_coverage_by_file,
                                                 config.minimum_coverage_by_file_overrides, baseline: baseline),
              :project_filename)
          add(:maximum_missed_per_file,
              CoverageViolations.maximum_missed_by_file(@result, config.maximum_missed_per_file,
                                                        config.maximum_missed_per_file_overrides, baseline: baseline),
              :project_filename)
          add(:baseline, CoverageViolations.baseline(@result, baseline), :project_filename)
        end

        # +owner+ names the violation's key for the file or group it is about.
        def add(setting, violations, owner = nil)
          violations.each do |violation|
            table = @errors[setting] ||= {}
            table = table[violation.fetch(owner)] ||= {} if owner
            criterion = ::SimpleCov.coverage_statistics_key(violation.fetch(:criterion))
            table[KEYS.fetch(criterion)] =
              violation.slice(:expected, :maximum, :actual, :actual_missed, :allowed_missed).compact
          end
        end
      end
    end
  end
end
