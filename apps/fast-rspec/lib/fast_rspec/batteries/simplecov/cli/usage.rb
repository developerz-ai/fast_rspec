# frozen_string_literal: true

module SimpleCov
  module CLI
    # What `simplecov help` and `--help` print.
    class Usage
      COMMANDS = {
        'coverage <path>' => 'Print coverage stats for the given file',
        'show <path>' => "Print the file's source annotated with hit counts and misses",
        'report' => 'Print the overall summary and group totals',
        'uncovered' => 'List the lowest-coverage files',
        'merge <files...>' => 'Merge multiple .resultset.json files',
        'diff <baseline>' => 'Show per-file coverage delta vs baseline',
        'patch' => 'Show coverage of the lines a change touched',
        'open' => 'Open the HTML report in the default browser',
        'clean' => 'Remove the coverage report directory',
        'help' => 'Show this message',
        'version' => 'Print the version (also --version / -v)'
      }.freeze

      KINDS = 'github, gitlab, rdjson, azure, teamcity, or buildkite'
      # Of one command, or of several. %<name>s is a path of this project's.
      OPTIONS = {
        'coverage / show / report / uncovered / diff / patch' => {
          '--input PATH' => 'Read from PATH instead of %<report>s',
          '--no-color' => 'Disable colorized percentages (also honors NO_COLOR / FORCE_COLOR env)'
        },
        'coverage' => { '--json' => "Print the file's JSON entry verbatim" },
        'show' => {
          '--uncovered-only' => 'Print only <path>:<ranges> of the missed lines',
          '--json' => 'Emit path, missed lines, per-line hits, and markers as JSON'
        },
        'report' => { '--json' => 'Emit totals and group sections as JSON' },
        'uncovered' => {
          '--threshold N' => 'Only show files below N%% coverage',
          '--top N' => 'Show at most N files (default: 10)',
          '--criterion C' => 'line, branch, or method (default: line)',
          '--missing' => 'Append the missed line ranges to each row',
          '--annotate KIND' => "Emit CI annotations instead of rows: #{KINDS}",
          '--json' => 'Emit results as a JSON array (for CI)'
        },
        'merge' => {
          '--output PATH' => 'Write merged resultset to PATH (default: %<resultset>s)',
          '--honor-timeout' => 'Drop entries older than merge_timeout',
          '--dry-run' => 'Print what would be written without writing',
          '-q, --quiet' => 'Suppress the success status line'
        },
        'diff' => {
          '--fail-on-drop' => "Exit non-zero when any file's coverage dropped vs baseline (deletions don't count)",
          '--json' => 'Emit results as a JSON array (for CI)',
          '--threshold N' => 'Only show files whose absolute delta in any criterion is at least N%%'
        },
        'patch' => {
          '--base REF' => 'Diff against the merge-base of REF for the touched lines ' \
                          "(default: origin's HEAD, else main)",
          '--minimum N' => 'Exit non-zero when patch coverage on any measured criterion is below N%%',
          '--find-renames' => 'Follow a renamed file instead of counting the moved file as all-new',
          '--annotate KIND' => "Emit CI annotations instead of rows: #{KINDS}",
          '--json' => 'Emit results as a JSON array (for CI)'
        },
        'open' => { '--report PATH' => 'Open PATH instead of %<page>s' },
        'clean' => {
          '--dry-run' => 'Print what would be removed without deleting',
          '-q, --quiet' => 'Suppress status lines'
        }
      }.freeze
      private_constant :COMMANDS, :KINDS, :OPTIONS

      def initialize(settings)
        @settings = settings
      end

      def all
        [
          'Usage: simplecov <command> [options]',
          ['Commands:', *COMMANDS.map { |command, text| "  #{row(command, text)}" }].join("\n"),
          "Every command answers `--help` / `-h`. Default paths follow a project's\n" \
          "`.simplecov` SimpleCov.coverage_dir (#{@settings.coverage_dir} for this run).",
          *OPTIONS.keys.map { |commands| options(commands) }
        ].join("\n\n")
      end

      def of(name)
        command = COMMANDS.find { |usage, _text| usage.split.first == name }
        sections = OPTIONS.keys.select { |commands| commands.split(' / ').include?(name) }
        sections = sections.map { |commands| options(commands) }
        ["Usage: simplecov #{name} [options]", row(*command), *sections].join("\n\n")
      end

      private

      def options(commands)
        paths = { report: @settings.report, page: @settings.page, resultset: @settings.resultset }
        rows = OPTIONS.fetch(commands).map { |option, text| "  #{row(option, format(text, paths))}" }
        ["#{commands} options:", *rows].join("\n")
      end

      def row(name, text) = "#{name.ljust(26)}#{text}"
    end
  end
end
