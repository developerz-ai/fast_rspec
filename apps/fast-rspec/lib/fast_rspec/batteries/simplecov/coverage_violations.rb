# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # What of a result does not meet the limits. Each violation is a Hash with the :criterion, what
  # was :expected (or the :maximum) and the :actual value, and where it is about a file or group,
  # which one.
  module CoverageViolations
    class << self
      def minimum_overall(result, thresholds) = below(result, thresholds)

      def maximum_overall(result, thresholds)
        compare(thresholds) do |criterion, expected|
          actual = percent(result, criterion)
          { expected: expected, actual: actual } if actual && actual > expected
        end
      end

      # +overrides+: path, directory with its slash, or Regexp => limits. A file with a floor of its
      # own in the +baseline+ answers to that one.
      def minimum_by_file(result, defaults, overrides = {}, baseline: nil)
        by_file(result, defaults, overrides, baseline) { |file, limits| below(file, limits) }
      end

      def minimum_by_group(result, thresholds)
        thresholds.flat_map do |name, limits|
          group = result.groups[name]
          warn_about_unknown_group(result, name) unless group || result.configured_group?(name)
          group ? below(group, limits).map { |violation| { group_name: name, **violation } } : []
        end
      end

      def maximum_missed(result, caps)
        compare(caps) do |criterion, maximum|
          missed = statistics(result, criterion)&.missed
          { maximum: maximum, actual: missed } if missed && missed > maximum
        end
      end

      def maximum_missed_by_file(result, defaults, overrides = {}, baseline: nil)
        by_file(result, defaults, overrides, baseline) { |file, caps| maximum_missed(file, caps) }
      end

      def baseline(result, baseline)
        return [] unless baseline

        result.files.flat_map do |file|
          floors = baseline.entry_for(file.project_filename) || {}
          violations = compare(floors) { |criterion, floor| fallen(statistics(file, criterion), floor) }
          violations.map { |violation| { **violation, **names(file) } }
        end
      end

      def maximum_drop(result, thresholds, last_run: nil, mode: ::SimpleCov.drop_baseline)
        return [] if thresholds.empty?

        before = previous_percentages(mode, last_run)
        compare(thresholds) do |criterion, maximum|
          previous = before[::SimpleCov.coverage_statistics_key(criterion)]
          current = percent(result, criterion)
          # Subtracting floats leaves noise far below what a limit can express.
          drop = (previous - current).floor(10) if previous.is_a?(Numeric) && current
          { maximum: maximum, actual: drop } if drop && drop > maximum
        end
      end

      private

      # Adds the criterion to what the block finds wrong with it.
      def compare(limits)
        limits.filter_map do |criterion, limit|
          violation = yield(criterion, limit)
          { criterion: criterion, **violation } if violation
        end
      end

      def below(source, limits)
        compare(limits) do |criterion, expected|
          actual = percent(source, criterion)
          { expected: expected, actual: actual } if actual && actual < expected
        end
      end

      def by_file(result, defaults, overrides, baseline)
        result.files.flat_map do |file|
          limits = overrides.inject(defaults) { |all, (target, own)| names?(target, file) ? all.merge(own) : all }
          limits = limits.reject { |criterion, _limit| baseline&.covers?(file.project_filename, criterion) }
          yield(file, limits).map { |violation| { **violation, **names(file) } }
        end
      end

      def names?(target, file)
        path = file.project_filename
        return target.match?(path) if target.is_a?(Regexp)

        target.end_with?('/') ? path.start_with?(target) : path == target
      end

      def names(file) = { filename: file.filename, project_filename: file.project_filename }

      def fallen(statistics, floor)
        return unless statistics

        actual = ::SimpleCov.round_coverage(statistics.percent)
        return if actual >= floor.percent || (floor.missed && statistics.missed <= floor.missed)

        { expected: floor.percent, allowed_missed: floor.missed, actual: actual, actual_missed: statistics.missed }
      end

      # nil when the criterion is not measured.
      def statistics(source, criterion) = source.coverage_statistics[::SimpleCov.coverage_statistics_key(criterion)]

      def percent(source, criterion)
        statistics = statistics(source, criterion)
        ::SimpleCov.round_coverage(statistics.percent) if statistics
      end

      def warn_about_unknown_group(result, name)
        return unless ::SimpleCov.print_errors

        ExitCodes.print_error "minimum_coverage_by_group: no group named '#{name}' exists. " \
                              "Available groups: #{result.groups.keys.join(', ')}"
      end

      # Criterion => percent of what a drop is measured from.
      def previous_percentages(mode, last_run)
        case mode
        when :median then medians(totals(History.read))
        when :branch
          branch, = History.git_info
          totals(History.read.select { |entry| branch && entry.is_a?(Hash) && entry['branch'] == branch }).last || {}
        else last_percentages(last_run || LastRun.read)
        end
      end

      # Files from before 0.20 have one number, the line coverage, as covered_percent.
      def last_percentages(last_run)
        percentages = last_run.is_a?(Hash) ? last_run[:result] : nil
        return {} unless percentages.is_a?(Hash)

        { **percentages, line: percentages[:line] || percentages[:covered_percent] }
      end

      def totals(entries)
        entries.filter_map { |entry| entry['totals'] if entry.is_a?(Hash) }
               .grep(Hash).map { |totals| totals.transform_keys(&:to_sym) }
      end

      def medians(runs)
        %i[line branch method].to_h do |criterion|
          sorted = runs.map { |run| run[criterion] }.grep(Numeric).sort
          # The one in the middle, or the two.
          middle = sorted[((sorted.size - 1) / 2)..(sorted.size / 2)]
          [criterion, (middle.sum.fdiv(middle.size) if sorted.any?)]
        end
      end
    end
  end
end
