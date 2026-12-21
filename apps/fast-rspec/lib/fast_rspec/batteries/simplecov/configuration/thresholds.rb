# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Limits that fail the run. Each is a Hash of criterion => percent; a bare number applies
    # to the primary criterion.
    module Thresholds
      def minimum_coverage(coverage = nil)
        return @minimum_coverage ||= {} unless coverage

        @minimum_coverage = parse_threshold(coverage, 'minimum_coverage')
      end

      def minimum_coverage_by_file(coverage = nil)
        return @minimum_coverage_by_file ||= {} unless coverage

        @minimum_coverage_by_file = parse_threshold(coverage, 'minimum_coverage_by_file')
      end

      def maximum_coverage_drop(coverage_drop = nil)
        return @maximum_coverage_drop ||= {} unless coverage_drop

        @maximum_coverage_drop = parse_threshold(coverage_drop, 'maximum_coverage_drop')
      end

      def refuse_coverage_drop(*criteria)
        criteria = coverage_criteria if criteria.empty?
        maximum_coverage_drop(criteria.to_h { |criterion| [criterion, 0] })
      end

      def raise_on_invalid_coverage(coverage, coverage_setting)
        coverage.each_key { |criterion| raise_if_criterion_disabled(criterion) }
        coverage.each_value do |percent|
          warn "The coverage you set for #{coverage_setting} is greater than 100%" if percent && percent > 100
        end
      end

      private

      def parse_threshold(coverage, setting)
        coverage = { primary_coverage => coverage } if coverage.is_a?(Numeric)
        raise_on_invalid_coverage(coverage, setting)
        coverage
      end
    end
  end
end
