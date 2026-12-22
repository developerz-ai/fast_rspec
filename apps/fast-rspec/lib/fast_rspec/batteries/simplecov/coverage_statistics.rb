# frozen_string_literal: true

module SimpleCov
  # The numbers of one criterion for a file or a list of files. +omitted+ counts the lines there
  # is nothing to run on.
  class CoverageStatistics
    attr_reader :total, :covered, :missed, :omitted, :strength, :percent

    def self.from(coverage_statistics)
      new(covered: coverage_statistics.sum(&:covered),
          missed: coverage_statistics.sum(&:missed),
          omitted: coverage_statistics.sum(&:omitted),
          total_strength: coverage_statistics.sum(0.0) { |stats| stats.strength * stats.total })
    end

    # Nothing to cover is fully covered, unless +percent+ says otherwise.
    def initialize(covered:, missed:, omitted: 0, total_strength: 0.0, percent: nil)
      @covered = covered
      @missed = missed
      @omitted = omitted
      @total = covered + missed
      @percent = percent || (missed.zero? ? 100.0 : covered * 100.0 / total)
      @strength = total.zero? ? 0.0 : total_strength.to_f / total
    end
  end
end
