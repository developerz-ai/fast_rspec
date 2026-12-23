# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Limits that fail the run. Each is a Hash of criterion => percent (or count of misses); a bare
    # number applies to the primary criterion.
    module Thresholds
      def minimum_coverage(coverage = nil)
        @minimum_coverage = percentages(coverage, :minimum_coverage) if coverage
        @minimum_coverage ||= {}
      end

      def maximum_coverage(coverage = nil)
        @maximum_coverage = percentages(coverage, :maximum_coverage) if coverage
        @maximum_coverage ||= {}
      end

      # Neither less nor more.
      def expected_coverage(coverage = nil)
        if coverage
          limits = percentages(coverage, :expected_coverage)
          @maximum_coverage = limits.dup
          @minimum_coverage = limits
        end
        minimum_coverage
      end

      def maximum_coverage_drop(coverage_drop = nil)
        @maximum_coverage_drop = percentages(coverage_drop, :maximum_coverage_drop) if coverage_drop
        @maximum_coverage_drop ||= {}
      end

      def refuse_coverage_drop(*criteria)
        criteria = coverage_criteria if criteria.empty?
        maximum_coverage_drop(criteria.to_h { |criterion| [criterion, 0] })
      end

      # Keys are criteria, for every file, or a path or Regexp for the files it names.
      def minimum_coverage_by_file(coverage = nil)
        return @minimum_coverage_by_file ||= {} unless coverage

        overrides, defaults = by_criterion(coverage).partition { |key, _limit| file_key?(key) }.map(&:to_h)
        overrides.transform_values! { |limits| by_criterion(limits) }
        by_file = { file: defaults, **overrides }
        deprecated('minimum_coverage_by_file', by_file.transform_keys(&:inspect), 'minimum')
        by_file.each_value { |limits| raise_on_invalid_coverage(limits, :minimum_coverage_by_file) }
        @minimum_coverage_by_file = defaults
        @minimum_coverage_by_file_overrides = overrides
      end

      def minimum_coverage_by_file_overrides = @minimum_coverage_by_file_overrides ||= {}

      # Group name => limits.
      def minimum_coverage_by_group(coverage = nil)
        return @minimum_coverage_by_group ||= {} unless coverage

        limits = coverage.transform_values { |group_limits| by_criterion(group_limits) }
        deprecated('minimum_coverage_by_group', limits.transform_keys { |name| "group(#{name.inspect})" }, 'minimum')
        @minimum_coverage_by_group = limits.to_h do |name, group_limits|
          [GroupNames.normalize(name), percentages(group_limits, :minimum_coverage_by_group)]
        end
      end

      # How many lines, branches or methods may be uncovered.
      def maximum_missed(counts = nil)
        @maximum_missed = missed_counts(counts, :maximum_missed) if counts
        @maximum_missed ||= {}
      end

      def maximum_missed_per_file(counts = nil)
        return @maximum_missed_per_file ||= {} unless counts

        deprecated('maximum_missed_per_file', { ':file' => by_criterion(counts) }, 'maximum_missed')
        @maximum_missed_per_file = missed_counts(counts, :maximum_missed_per_file)
      end

      def maximum_missed_per_file_overrides = @maximum_missed_per_file_overrides ||= {}

      def raise_on_invalid_coverage(coverage, coverage_setting)
        coverage.each_key { |criterion| raise_if_criterion_disabled(criterion) }
        coverage.each_value do |percent|
          warn "The coverage you set for #{coverage_setting} is greater than 100%" if percent && percent > 100
        end
      end

      def raise_on_invalid_missed(counts, setting)
        counts.each_key { |criterion| raise_if_criterion_disabled(criterion) }
        counts.each_value do |count|
          next if count.is_a?(Integer) && !count.negative?

          raise ConfigurationError, "#{setting} takes a non-negative integer count of misses, got #{count.inspect}"
        end
      end

      private

      def by_criterion(limits) = limits.is_a?(Numeric) ? { primary_coverage => limits } : limits

      def percentages(limits, setting)
        by_criterion(limits).tap { |percentages| raise_on_invalid_coverage(percentages, setting) }
      end

      def missed_counts(limits, setting)
        by_criterion(limits).tap { |counts| raise_on_invalid_missed(counts, setting) }
      end

      def file_key?(key)
        return !key.is_a?(Symbol) if key.is_a?(Symbol) || key.is_a?(String) || key.is_a?(Regexp)

        raise ConfigurationError, 'minimum_coverage_by_file keys must be Symbol (criterion), String, or Regexp; ' \
                                  "got #{key.inspect}"
      end

      # Spells the same limits as `coverage` blocks. +limits+: target as code => criterion => limit.
      def deprecated(setting, limits, verb)
        statements = Hash.new { |all, criterion| all[criterion] = [] }
        limits.each do |target, by_criterion|
          by_criterion.each { |criterion, limit| statements[criterion] << "#{verb} #{limit}, per: #{target}" }
        end
        blocks = statements.map { |criterion, lines| "  coverage(#{criterion.inspect}) { #{lines.join('; ')} }" }
        Deprecation.warn("`SimpleCov.#{setting}` is deprecated. Replace it with:\n#{blocks.join("\n")}")
      end
    end
  end
end
