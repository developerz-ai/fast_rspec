# frozen_string_literal: true

module SimpleCov
  module ExitCodes
    # One kind of limit: whether the result meets it, and what to say when it does not.
    class Check
      def initialize(result, thresholds)
        @result = result
        @thresholds = thresholds
      end

      def failing? = violations.any?

      def violations = @violations ||= compute_violations

      def report_lines = violations.flat_map { |violation| violation_lines(violation) }

      def report = report_lines.each { |line| ExitCodes.print_error(line) }

      def exit_code = MINIMUM_COVERAGE

      private

      attr_reader :result, :thresholds

      def criterion(violation) = violation.fetch(:criterion).capitalize

      def units(violation)
        { line: 'lines', branch: 'branches', method: 'methods' }
          .fetch(::SimpleCov.coverage_statistics_key(violation.fetch(:criterion)))
      end

      def actual(violation) = Color.colorize_percent(violation.fetch(:actual))

      def below_minimum(violation, what)
        format('%<what>s (%<actual>s) is below the expected minimum coverage (%<expected>.2f%%)',
               what: "#{criterion(violation)} #{what}", actual: actual(violation), expected: violation.fetch(:expected))
      end
    end

    class MinimumOverallCoverageCheck < Check
      WORST_FILES = 5
      private_constant :WORST_FILES

      private

      def compute_violations = CoverageViolations.minimum_overall(result, thresholds)

      def violation_lines(violation)
        ["#{below_minimum(violation, 'coverage')}.", *worst_files(violation.fetch(:criterion))]
      end

      def worst_files(criterion)
        key = ::SimpleCov.coverage_statistics_key(criterion)
        files = result.files.map { |file| [file.coverage_statistics[key]&.percent || 100, file.project_filename] }
        worst = files.select { |percent, _path| percent < 100 }.min_by(WORST_FILES) { |percent, _path| percent }
        return [] if worst.empty?

        ["  Lowest-coverage files (#{criterion}):",
         *worst.map { |percent, path| "    #{Color.colorize_percent(percent, format('%6.2f%%', percent))}  #{path}" }]
      end
    end

    class MaximumOverallCoverageCheck < Check
      def exit_code = MAXIMUM_COVERAGE

      private

      def compute_violations = CoverageViolations.maximum_overall(result, thresholds)

      def violation_lines(violation)
        [format('%<criterion>s coverage (%<actual>s) is above the expected maximum coverage (%<expected>.2f%%). ' \
                'Time to bump the threshold!',
                criterion: criterion(violation), actual: actual(violation), expected: violation.fetch(:expected))]
      end
    end

    # With limits for some files only, and files that a baseline exempts.
    class FileCheck < Check
      def initialize(result, thresholds, overrides = {}, baseline: nil)
        super(result, thresholds)
        @overrides = overrides
        @baseline = baseline
      end
    end
    private_constant :FileCheck

    class MinimumCoverageByFileCheck < FileCheck
      private

      def compute_violations
        CoverageViolations.minimum_by_file(result, thresholds, @overrides, baseline: @baseline)
      end

      def violation_lines(violation)
        ["#{below_minimum(violation, 'coverage by file')} in #{violation.fetch(:project_filename)}."]
      end
    end

    class MinimumCoverageByGroupCheck < Check
      private

      def compute_violations = CoverageViolations.minimum_by_group(result, thresholds)

      def violation_lines(violation)
        ["#{below_minimum(violation, 'coverage by group')} in #{violation.fetch(:group_name)}."]
      end
    end

    class MaximumCoverageDropCheck < Check
      def exit_code = MAXIMUM_COVERAGE_DROP

      private

      def compute_violations = CoverageViolations.maximum_drop(result, thresholds)

      def violation_lines(violation)
        [Color.colorize(format('%<criterion>s coverage has dropped by %<drop>.2f%% since the last time ' \
                               '(maximum allowed: %<maximum>.2f%%).',
                               criterion: criterion(violation), drop: violation.fetch(:actual),
                               maximum: violation.fetch(:maximum)), :red)]
      end
    end

    class MaximumMissedCheck < Check
      private

      def compute_violations = CoverageViolations.maximum_missed(result, thresholds)

      def violation_lines(violation)
        ["Missed #{units(violation)} (#{violation.fetch(:actual)}) exceed the configured maximum_missed " \
         "(#{violation.fetch(:maximum)})."]
      end
    end

    class MaximumMissedPerFileCheck < FileCheck
      private

      def compute_violations
        CoverageViolations.maximum_missed_by_file(result, thresholds, @overrides, baseline: @baseline)
      end

      def violation_lines(violation)
        ["Missed #{units(violation)} (#{violation.fetch(:actual)}) exceed the configured maximum_missed_per_file " \
         "(#{violation.fetch(:maximum)}) in #{violation.fetch(:project_filename)}."]
      end
    end

    # +thresholds+ is the Baseline, or nil.
    class BaselineCheck < Check
      private

      def compute_violations = CoverageViolations.baseline(result, thresholds)

      def violation_lines(violation)
        allowed = violation.fetch(:allowed_missed)
        missed = " (#{violation.fetch(:actual_missed)} uncovered #{units(violation)}, #{allowed} allowed)" if allowed
        ["#{criterion(violation)} coverage (#{actual(violation)}) dropped below its baseline floor " \
         "(#{violation.fetch(:expected)}%) in #{violation.fetch(:project_filename)}#{missed}."]
      end
    end
  end
end
