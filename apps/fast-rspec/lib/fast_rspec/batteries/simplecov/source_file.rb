# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # One file with its source and coverage.
  class SourceFile
    base = 'fast_rspec/batteries/simplecov/source_file'
    autoload :KeyParser, "#{base}/key_parser"
    autoload :Line,      "#{base}/line"
    autoload :Reader,    "#{base}/reader"
    autoload :Regions,   "#{base}/regions"
    autoload :SkipChunks, "#{base}/skip_chunks"
    %i[Region Branch Method].each { |name| autoload name, "#{base}/region" }

    attr_reader :filename, :coverage_data

    # +loaded+ is false for a file whose coverage is simulated.
    def initialize(filename, coverage_data, loaded: true)
      @filename = filename
      @coverage_data = coverage_data.is_a?(Array) ? { 'lines' => coverage_data } : coverage_data
      @loaded = loaded
    end

    # What `line_hits` holds for a line that is left out.
    SKIPPED = :skipped

    # The path from SimpleCov.root on: lib/calculator.rb.
    def project_filename
      root = "#{::SimpleCov.root.to_s.delete_suffix('/')}/"
      filename.delete_prefix(root)
    end

    def not_loaded? = !@loaded

    # Its lines, in UTF-8.
    def src = @src ||= Reader.read(filename)
    alias source src

    # Criterion => CoverageStatistics, or the statistics of one criterion.
    def coverage_statistics(criterion = nil)
      @coverage_statistics ||= {
        line: line_statistics,
        branch: region_statistics('branches', covered_branches, missed_branches),
        method: region_statistics('methods', covered_methods, missed_methods)
      }
      criterion ? @coverage_statistics[criterion] : @coverage_statistics
    end

    def covered_percent(criterion = :line) = coverage_statistics(criterion)&.percent
    def covered_strength(criterion = :line) = coverage_statistics(criterion)&.strength

    # Per line: its hits, nil when there is nothing to run, or SKIPPED. Totals and reports read
    # this; a Line object each is for whoever asks for `lines`.
    def line_hits
      @line_hits ||= begin
        hits = (coverage_data['lines'] || []).first(src.size)
        hits[src.size - 1] ||= nil if src.any?
        skipping.ranges(:line).each { |range| hits.fill(SKIPPED, (range.begin - 1)..(range.end - 1)) }
        hits
      end
    end

    def lines = @lines ||= build_lines
    alias source_lines lines

    def covered_lines = @covered_lines ||= lines.select(&:covered?)
    def missed_lines = @missed_lines ||= lines.select(&:missed?)
    def never_lines = @never_lines ||= lines.select(&:never?)
    def skipped_lines = @skipped_lines ||= lines.select(&:skipped?)

    def lines_of_code = coverage_statistics(:line)&.total || 0
    def relevant_lines = lines_of_code
    def no_lines? = line_hits.all?(&:nil?)

    # Counted from 1.
    def line(number) = lines[number - 1]

    def branches = @branches ||= Regions.new(self, skipping.ranges(:branch)).branches
    def covered_branches = @covered_branches ||= branches.select(&:covered?)
    def missed_branches = @missed_branches ||= branches.select(&:missed?)
    def total_branches = @total_branches ||= covered_branches + missed_branches
    def no_branches? = total_branches.empty?

    # Line number => [[type, hits], ...] for the lines that decide between branches.
    def branches_report
      @branches_report ||= branches.reject(&:skipped?).group_by(&:report_line)
                                   .transform_values { |arms| arms.map(&:report) }
    end

    def branches_for_line(line_number) = branches_report.fetch(line_number, [])

    def line_with_missed_branch?(line_number) = branches_for_line(line_number).any? { |_type, hits| hits.zero? }

    def methods = @methods ||= Regions.new(self, skipping.ranges(:method)).methods
    def covered_methods = @covered_methods ||= methods.select(&:covered?)
    def missed_methods = @missed_methods ||= methods.select(&:missed?)

    def branches_coverage_percent
      Deprecation.warn('`SimpleCov::SourceFile#branches_coverage_percent` is deprecated. ' \
                       'Use `covered_percent(:branch)`.')
      covered_percent(:branch)
    end

    def methods_coverage_percent
      Deprecation.warn('`SimpleCov::SourceFile#methods_coverage_percent` is deprecated. ' \
                       'Use `covered_percent(:method)`.')
      covered_percent(:method)
    end

    private

    def skipping = @skipping ||= SkipChunks.new(filename, src)

    def line_statistics
      covered = missed = omitted = strength = 0
      line_hits.each do |hits|
        next omitted += 1 if hits.nil?
        next if hits == SKIPPED
        next missed += 1 if hits.zero?

        covered += 1
        strength += hits
      end
      CoverageStatistics.new(covered: covered, missed: missed, omitted: omitted, total_strength: strength)
    end

    # Of a file that was not loaded and could not be analysed nobody knows what it misses.
    def region_statistics(mode, covered, missed)
      unknown = not_loaded? && coverage_data[mode].nil?
      CoverageStatistics.new(covered: covered.size, missed: missed.size, total_strength: covered.sum(&:coverage),
                             percent: (0.0 if unknown))
    end

    def build_lines
      hits = coverage_data['lines'] || []
      src.each_with_index.map do |text, index|
        line = Line.new(text, index + 1, hits[index])
        line.skipped! if line_hits[index] == SKIPPED
        line
      end
    end
  end
end
