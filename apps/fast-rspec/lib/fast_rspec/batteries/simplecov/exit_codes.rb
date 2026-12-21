# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module ExitCodes
    SUCCESS = 0
    EXCEPTION = 1
    MINIMUM_COVERAGE = 2
    MAXIMUM_COVERAGE_DROP = 3

    # A limit per criterion and what the result makes of it. Subclasses say what is compared.
    class ThresholdCheck
      def initialize(result, limits)
        @result = result
        @limits = limits
      end

      def failing? = violations.any?

      # Not `warn`, which says nothing under -W0.
      def report = violations.each { |message| $stderr.write(message, "\n") }

      private

      attr_reader :result, :limits

      def violations
        @violations ||= limits.flat_map { |criterion, limit| check(criterion, limit) }
      end

      # nil when the engine cannot measure the criterion; enable_coverage has warned about it.
      def statistics(criterion) = result.coverage_statistics[criterion]
    end

    class MinimumOverallCoverageCheck < ThresholdCheck
      def exit_code = MINIMUM_COVERAGE

      private

      def check(criterion, minimum)
        percent = statistics(criterion)&.percent
        return [] if percent.nil? || percent >= minimum

        [format('%<name>s coverage (%<actual>.2f%%) is below the expected minimum coverage (%<minimum>.2f%%).',
                name: criterion.capitalize, actual: ::SimpleCov.round_coverage(percent), minimum: minimum)]
      end
    end

    class MinimumCoverageByFileCheck < ThresholdCheck
      def exit_code = MINIMUM_COVERAGE

      private

      def check(criterion, minimum)
        percentages = result.coverage_statistics_by_file.fetch(criterion, []).map do |stats|
          ::SimpleCov.round_coverage(stats.percent)
        end
        percentages.select { |percent| percent < minimum }.map do |percent|
          format('%<name>s coverage by file (%<actual>.2f%%) is below the expected minimum coverage (%<minimum>.2f%%).',
                 name: criterion.capitalize, actual: percent, minimum: minimum)
        end
      end
    end

    class MaximumCoverageDropCheck < ThresholdCheck
      # Subtracting floats leaves noise far below what a limit can express.
      ACCURACY = 10

      def exit_code = MAXIMUM_COVERAGE_DROP

      private

      def check(criterion, maximum)
        drop = drop_percent(criterion)
        return [] if drop.nil? || drop <= maximum

        [format('%<name>s coverage has dropped by %<drop>.2f%% since the last time (maximum allowed: %<maximum>.2f%%).',
                name: criterion.capitalize, drop: ::SimpleCov.round_coverage(drop), maximum: maximum)]
      end

      def drop_percent(criterion)
        previous = previous_percent(criterion)
        current = statistics(criterion)&.percent
        (previous - ::SimpleCov.round_coverage(current)).floor(ACCURACY) if previous && current
      end

      # Files from before 0.20 have one number, the line coverage, as covered_percent.
      def previous_percent(criterion)
        previous = last_run&.fetch(:result) || {}
        previous[criterion] || (previous[:covered_percent] if criterion == :line)
      end

      def last_run
        return @last_run if defined?(@last_run)

        @last_run = LastRun.read
      end
    end

    module ExitCodeHandling
      module_function

      # Reports the first limit that is not met and returns its exit code.
      def call(result, coverage_limits:)
        failing = coverage_checks(result, coverage_limits).find(&:failing?)
        return SUCCESS unless failing

        failing.report
        failing.exit_code
      end

      def coverage_checks(result, limits)
        [
          MinimumOverallCoverageCheck.new(result, limits.minimum_coverage),
          MinimumCoverageByFileCheck.new(result, limits.minimum_coverage_by_file),
          MaximumCoverageDropCheck.new(result, limits.maximum_coverage_drop)
        ]
      end
    end
  end
end
