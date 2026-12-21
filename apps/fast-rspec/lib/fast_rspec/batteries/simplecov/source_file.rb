# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # One file with its source and coverage.
  class SourceFile
    base = 'fast_rspec/batteries/simplecov/source_file'
    autoload :KeyParser, "#{base}/key_parser"
    autoload :Line,      "#{base}/line"
    autoload :Reader,    "#{base}/reader"
    %i[Region Branch Method].each { |name| autoload name, "#{base}/region" }

    attr_reader :filename, :coverage_data

    def initialize(filename, coverage_data)
      @filename = filename
      @coverage_data = coverage_data.is_a?(Array) ? { 'lines' => coverage_data } : coverage_data
    end

    # What `line_hits` holds for a line inside a :nocov: block.
    SKIPPED = :skipped

    # The path below SimpleCov.root, with its leading slash.
    def project_filename = filename.delete_prefix(::SimpleCov.root)

    # Its lines, in UTF-8.
    def src = @src ||= Reader.read(filename)
    alias source src

    def coverage_statistics
      @coverage_statistics ||= {
        line: line_statistics,
        branch: CoverageStatistics.new(covered: covered_branches.size, missed: missed_branches.size),
        **method_statistics
      }
    end

    # Per line: its hits, nil when there is nothing to run, or SKIPPED. Totals and reports read
    # this; a Line object each is for whoever asks for `lines`.
    def line_hits
      @line_hits ||= begin
        hits = coverage_data['lines'] || []
        warn_about_extra_data(hits.size) if hits.size > src.size
        hits = hits.first(src.size)
        hits[src.size - 1] ||= nil if src.any?
        nocov_ranges.each { |range| hits.fill(SKIPPED, (range.begin - 1)..(range.end - 1)) }
        hits
      end
    end

    def lines = @lines ||= build_lines
    alias source_lines lines

    def covered_lines = @covered_lines ||= lines.select(&:covered?)
    def missed_lines = @missed_lines ||= lines.select(&:missed?)
    def never_lines = @never_lines ||= lines.select(&:never?)
    def skipped_lines = @skipped_lines ||= lines.select(&:skipped?)

    def lines_of_code = coverage_statistics[:line].total
    def covered_percent = coverage_statistics[:line].percent
    def covered_strength = coverage_statistics[:line].strength
    def relevant_lines = lines_of_code
    def no_lines? = line_hits.all?(&:nil?)

    # Counted from 1.
    def line(number) = lines[number - 1]

    def branches = @branches ||= skip_marked(build_branches)
    def covered_branches = @covered_branches ||= branches.select(&:covered?)
    def missed_branches = @missed_branches ||= branches.select(&:missed?)
    def total_branches = @total_branches ||= covered_branches + missed_branches
    def no_branches? = total_branches.empty?
    def branches_coverage_percent = coverage_statistics[:branch].percent

    # Line number => [[type, hits], ...] for the lines that decide between branches.
    def branches_report
      @branches_report ||= branches.reject(&:skipped?).group_by(&:report_line)
                                   .transform_values { |arms| arms.map(&:report) }
    end

    def branches_for_line(line_number) = branches_report.fetch(line_number, [])

    def line_with_missed_branch?(line_number) = branches_for_line(line_number).any? { |_type, hits| hits.zero? }

    def methods = @methods ||= skip_marked(build_methods)
    def covered_methods = @covered_methods ||= methods.select(&:covered?)
    def missed_methods = @missed_methods ||= methods.select(&:missed?)

    private

    def method_statistics
      return {} unless ::SimpleCov.method_coverage?

      { method: CoverageStatistics.new(covered: covered_methods.size, missed: missed_methods.size) }
    end

    def line_statistics
      covered = missed = strength = 0
      line_hits.each do |hits|
        next if hits.nil? || hits == SKIPPED
        next missed += 1 if hits.zero?

        covered += 1
        strength += hits
      end
      CoverageStatistics.new(covered: covered, missed: missed, total_strength: strength)
    end

    def build_lines
      hits = coverage_data['lines'] || []
      src.each_with_index.map do |text, index|
        line = Line.new(text, index + 1, hits[index])
        line.skipped! if line_hits[index] == SKIPPED
        line
      end
    end

    # The file changed after it was measured.
    def warn_about_extra_data(size)
      warn "Warning: coverage data provided by Coverage [#{size}] exceeds number of lines in #{filename} [#{src.size}]"
    end

    # Line ranges between two :nocov: comments; an unclosed one reaches the end of the file.
    def nocov_ranges
      @nocov_ranges ||= begin
        marks = src.each_index.select { |index| LinesClassifier.no_cov_line?(src[index]) }.map(&:succ)
        marks.each_slice(2).map { |first, last| first..(last || src.size) }
      end
    end

    def skip_marked(regions)
      regions.each { |region| region.skipped! if nocov_ranges.any? { |range| region.overlaps_with?(range) } }
    end

    def build_branches
      coverage_data.fetch('branches', {}).flat_map do |condition, arms|
        condition_line = KeyParser.parse_branch(condition)[2]
        arms.map do |arm, hits|
          type, _id, start_line, _start_column, end_line, _end_column = KeyParser.parse_branch(arm)
          Branch.new(start_line: start_line, end_line: end_line, coverage: hits,
                     inline: start_line == condition_line, type: type)
        end
      end
    end

    def build_methods
      coverage_data.fetch('methods', {}).map do |key, hits|
        owner, name, start_line, _start_column, end_line, _end_column = KeyParser.parse_method(key)
        Method.new(owner: owner, name: name, start_line: start_line, end_line: end_line, coverage: hits)
      end
    end
  end
end
