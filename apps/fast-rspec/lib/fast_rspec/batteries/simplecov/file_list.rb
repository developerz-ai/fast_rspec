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

    # Criterion => CoverageStatistics, or the statistics of one criterion. Only what is measured.
    def coverage_statistics(criterion = nil)
      @coverage_statistics ||= coverage_statistics_by_file.transform_values { |stats| CoverageStatistics.from(stats) }
      criterion ? @coverage_statistics[criterion] : @coverage_statistics
    end

    # Criterion => one CoverageStatistics per file.
    def coverage_statistics_by_file
      @coverage_statistics_by_file ||= measured_criteria.to_h do |criterion|
        [criterion, @files.filter_map { |file| file.coverage_statistics[criterion] }]
      end
    end

    def covered_percent(criterion = :line) = coverage_statistics(criterion)&.percent
    def covered_strength(criterion = :line) = coverage_statistics(criterion)&.strength

    # Those of a criterion that is off are nil.
    def covered_lines = coverage_statistics(:line)&.covered
    def missed_lines = coverage_statistics(:line)&.missed
    def lines_of_code = coverage_statistics(:line)&.total
    def never_lines = sum { |file| file.never_lines.size }
    def skipped_lines = sum { |file| file.skipped_lines.size }

    def total_branches = coverage_statistics(:branch)&.total
    def covered_branches = coverage_statistics(:branch)&.covered
    def missed_branches = coverage_statistics(:branch)&.missed
    def branch_covered_percent = covered_percent(:branch)

    def total_methods = coverage_statistics(:method)&.total
    def covered_methods = coverage_statistics(:method)&.covered
    def missed_methods = coverage_statistics(:method)&.missed
    def method_covered_percent = covered_percent(:method)

    def covered_percentages = map(&:covered_percent)
    def least_covered_file = min_by { |file| file.covered_percent || 0.0 }&.filename

    private

    def measured_criteria = %i[line branch method].select { |name| ::SimpleCov.public_send(:"#{name}_coverage?") }
  end
end
