# frozen_string_literal: true

require 'forwardable'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Source files and their totals.
  class FileList
    include Enumerable
    extend Forwardable

    def_delegators :@files, :each, :size, :map, :count, :empty?, :length, :to_a, :to_ary

    def initialize(files)
      @files = files
    end

    def coverage_statistics
      @coverage_statistics ||= coverage_statistics_by_file.transform_values { |stats| CoverageStatistics.from(stats) }
    end

    # Criterion => one CoverageStatistics per file.
    def coverage_statistics_by_file
      @coverage_statistics_by_file ||= measured_criteria.to_h do |criterion|
        [criterion, @files.map { |file| file.coverage_statistics.fetch(criterion) }]
      end
    end

    def covered_lines = coverage_statistics[:line].covered
    def missed_lines = coverage_statistics[:line].missed
    def lines_of_code = coverage_statistics[:line].total
    def covered_percent = coverage_statistics[:line].percent
    def covered_strength = coverage_statistics[:line].strength
    def never_lines = empty? ? 0.0 : sum { |file| file.never_lines.size }
    def skipped_lines = empty? ? 0.0 : sum { |file| file.skipped_lines.size }

    # nil unless branch coverage is on.
    def total_branches = coverage_statistics[:branch]&.total
    def covered_branches = coverage_statistics[:branch]&.covered
    def missed_branches = coverage_statistics[:branch]&.missed
    def branch_covered_percent = coverage_statistics[:branch]&.percent

    def covered_percentages = map(&:covered_percent)
    def least_covered_file = min_by(&:covered_percent).filename

    private

    def measured_criteria
      criteria = [:line]
      criteria << :branch if ::SimpleCov.branch_coverage?
      criteria << :method if ::SimpleCov.method_coverage?
      criteria
    end
  end
end
