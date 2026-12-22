# frozen_string_literal: true

require 'forwardable'
require 'fast_rspec/batteries/simplecov/formatter'

module SimpleCov
  # Coverage of one or several merged test suites, filtered and ready to report.
  class Result
    extend Forwardable

    # What decides which files a result has and how they are grouped: the configuration, unless
    # told otherwise.
    FilterConfig = Struct.new(:filters, :cover_filters, :groups) do
      def initialize(filters: ::SimpleCov.filters, cover_filters: ::SimpleCov.cover_filters,
                     groups: ::SimpleCov.groups)
        super(filters, cover_filters, groups)
      end

      def covers?(file) = cover_filters.empty? || cover_filters.any? { |filter| filter.matches?(file) }
    end

    # Path => coverage, before filters.
    attr_reader :original_result
    attr_reader :files, :tracked_files, :run_id, :worker_id
    alias source_files files

    attr_writer :created_at, :command_name, :command_names

    def_delegators :files, :covered_percent, :covered_percentages, :least_covered_file, :covered_strength,
                   :covered_lines, :missed_lines, :total_branches, :covered_branches, :missed_branches,
                   :total_methods, :covered_methods, :missed_methods,
                   :coverage_statistics, :coverage_statistics_by_file
    def_delegator :files, :lines_of_code, :total_lines

    # The inverse of to_hash, one Result per command.
    def self.from_hash(hash)
      hash.map do |command_name, data|
        new(data.fetch('coverage'), command_name: command_name, created_at: Time.at(data.fetch('timestamp')),
                                    tracked_files: data['tracked_files'], run_id: data['run_id'],
                                    worker_id: data['worker_id'])
      end
    end

    # +report+: this is what gets formatted, so say what is missing from it.
    def initialize(original_result, command_name: nil, created_at: nil, report: false, **details)
      @original_result = original_result.freeze
      @command_name = command_name
      @created_at = created_at
      @tracked_files = details[:tracked_files].to_a
      @run_id, @worker_id = details.values_at(:run_id, :worker_id)
      @filter_config = details[:filter_config] || FilterConfig.new
      # Test suites load files they delete again; there is no source to show for those.
      existing, gone = original_result.partition { |path, _coverage| File.file?(path) }
      files = source_files_for(existing, details[:not_loaded_files] || [])
      @files = FileList.new(files.select { |file| @filter_config.covers?(file) })
      apply_filters!(@filter_config.filters)
      warn_about_missing(gone.map(&:first), none_left: existing.empty?) if report && gone.any?
    end

    def filenames = files.map(&:filename)
    def groups = @groups ||= ::SimpleCov.grouped(files, groups: @filter_config.groups)
    def configured_group?(name) = @filter_config.groups.key?(name)
    def created_at = @created_at ||= Time.now

    # Which test covered what: nil, as upstream has it for a run without `track_tests`. Formatters ask.
    def contexts = nil
    def command_name = @command_name ||= ::SimpleCov.command_name

    # Of a merged result, each suite's.
    def command_names = @command_names ||= [command_name]

    # By absolute or project path.
    def source_file_for(path)
      path = File.expand_path(path, ::SimpleCov.root)
      files.find { |file| file.filename == path }
    end

    def coverage_for(path) = source_file_for(path)&.coverage_statistics

    # nil when no formatter is wanted.
    def format!
      return unless ::SimpleCov.formatter

      Formatter.format(::SimpleCov.formatter, self).tap { Formatter.stamp }
    end

    # This command's entry in .resultset.json.
    def to_hash
      coverage = original_result.slice(*filenames).transform_values { |modes| modes.transform_keys(&:to_s) }
      data = { 'coverage' => coverage, 'timestamp' => created_at.to_f, 'run_id' => run_id, 'worker_id' => worker_id,
               'tracked_files' => (tracked_files unless tracked_files.empty?) }
      { command_name => data.compact }
    end

    private

    # undercover wraps it and compares `@files` from before with that from after, so both go by these names.
    def apply_filters!(filters)
      @files = FileList.new(@files.reject { |file| filters.any? { |filter| filter.matches?(file) } })
    end

    def source_files_for(coverage, not_loaded)
      not_loaded = not_loaded.to_set
      coverage.sort.map do |path, modes|
        modes = modes.transform_keys(&:to_s) if modes.is_a?(Hash)
        SourceFile.new(path, modes, loaded: !not_loaded.include?(path))
      end
    end

    def warn_about_missing(paths, none_left:)
      return unless ::SimpleCov.final_result_process?

      list = paths.first(5).join(', ')
      list += " (+#{paths.size - 5} more)" if paths.size > 5
      message = if none_left
                  "SimpleCov dropped all #{paths.size} source file(s) from the result — none of the paths in the " \
                    "resultset exist on this filesystem: #{list}. If you're running `SimpleCov.collate`, the source " \
                    'files must be available at the same absolute paths as when the individual resultsets were ' \
                    'generated.'
                else
                  "SimpleCov dropped #{paths.size} source file(s) from the result because they don't exist on this " \
                    "filesystem: #{list}. They were tracked in the resultset but have since moved or been removed."
                end
      warn Color.colorize(message, :yellow)
    end
  end
end
