# frozen_string_literal: true

module SimpleCov
  # The numbers of one criterion for a file or a list of files.
  class CoverageStatistics
    attr_reader :total, :covered, :missed, :strength, :percent

    def self.from(coverage_statistics)
      new(covered: coverage_statistics.sum(&:covered),
          missed: coverage_statistics.sum(&:missed),
          total_strength: coverage_statistics.sum(0.0) { |stats| stats.strength * stats.total })
    end

    # Nothing to cover is fully covered.
    def initialize(covered:, missed:, total_strength: 0.0)
      @covered = covered
      @missed = missed
      @total = covered + missed
      @percent = missed.zero? ? 100.0 : covered * 100.0 / total
      @strength = total.zero? ? 0.0 : total_strength.to_f / total
    end
  end
end
