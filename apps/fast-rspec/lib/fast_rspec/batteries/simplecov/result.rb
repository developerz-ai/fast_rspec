# frozen_string_literal: true

require 'forwardable'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Coverage of one or several merged test suites, filtered and ready to report.
  class Result
    extend Forwardable

    # Path => coverage, before filters.
    attr_reader :original_result
    attr_reader :files
    alias source_files files

    attr_writer :created_at, :command_name

    def_delegators :files, :covered_percent, :covered_percentages, :least_covered_file, :covered_strength,
                   :covered_lines, :missed_lines, :total_branches, :covered_branches, :missed_branches,
                   :coverage_statistics, :coverage_statistics_by_file
    def_delegator :files, :lines_of_code, :total_lines

    # The inverse of to_hash, one Result per command.
    def self.from_hash(hash)
      hash.map do |command_name, data|
        new(data.fetch('coverage'), command_name: command_name, created_at: Time.at(data['timestamp']))
      end
    end

    def initialize(original_result, command_name: nil, created_at: nil)
      @original_result = original_result.freeze
      @command_name = command_name
      @created_at = created_at
      # Test suites load files they delete again; there is no source to show for those.
      existing = ResultAdapter.call(original_result).select { |path, _coverage| File.file?(path) }
      @files = ::SimpleCov.filtered(existing.sort.map { |path, coverage| SourceFile.new(path, coverage) })
    end

    def filenames = files.map(&:filename)
    def groups = @groups ||= ::SimpleCov.grouped(files)
    def created_at = @created_at ||= Time.now
    def command_name = @command_name ||= ::SimpleCov.command_name

    def format! = ::SimpleCov.formatter.new.format(self)

    # This command's entry in .resultset.json.
    def to_hash
      { command_name => { 'coverage' => original_result.slice(*filenames), 'timestamp' => created_at.to_i } }
    end
  end
end
