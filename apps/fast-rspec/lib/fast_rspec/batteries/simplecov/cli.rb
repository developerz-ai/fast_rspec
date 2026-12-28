# frozen_string_literal: true

require 'json'
require 'optparse'
require 'fast_rspec/batteries/simplecov/version'

module SimpleCov
  # The `simplecov` command. It answers questions about the reports that a run has left, so it does without the rest of
  # the library, unless it has a .simplecov to read or results to merge.
  module CLI
    base = 'fast_rspec/batteries/simplecov/cli'

    autoload :AnnotatedSource, "#{base}/annotated_source"
    autoload :Annotations,     "#{base}/annotations"
    autoload :ChangedLines,    "#{base}/changed_lines"
    autoload :Clean,           "#{base}/clean"
    autoload :Command,         "#{base}/command"
    autoload :Coverage,        "#{base}/coverage"
    autoload :CoverageFile,    "#{base}/coverage_file"
    autoload :Diff,            "#{base}/diff"
    autoload :Entry,           "#{base}/entry"
    autoload :Git,             "#{base}/git"
    autoload :Merge,           "#{base}/merge"
    autoload :Open,            "#{base}/open"
    autoload :Patch,           "#{base}/patch"
    autoload :PatchTable,      "#{base}/patch_table"
    autoload :Ranges,          "#{base}/ranges"
    autoload :Report,          "#{base}/report"
    autoload :Settings,        "#{base}/settings"
    autoload :Show,            "#{base}/show"
    autoload :Uncovered,       "#{base}/uncovered"
    autoload :Usage,           "#{base}/usage"

    COMMANDS = {
      'coverage' => :Coverage, 'show' => :Show, 'report' => :Report, 'uncovered' => :Uncovered, 'merge' => :Merge,
      'diff' => :Diff, 'patch' => :Patch, 'open' => :Open, 'clean' => :Clean
    }.freeze
    # Upstream's others.
    NOT_PROVIDED = %w[run status history badge tests affected ratchet dead-code serve watch completions].freeze
    CRITERIA = { line: 'lines', branch: 'branches', method: 'methods' }.freeze

    # What ends a command with exit code 1 and one line on stderr.
    class Failure < StandardError; end

    module_function

    # The exit code.
    def run(argv, stdout: $stdout, stderr: $stderr)
      name, *arguments = argv.map { |argument| utf8(argument) }
      case name
      when nil, 'help', '--help', '-h' then stdout.puts(Usage.new(Settings.new(stderr)).all)
      when 'version', '--version', '-v' then stdout.puts("simplecov #{VERSION}")
      else return start(name, arguments, stdout, stderr)
      end
      0
    end

    def start(name, arguments, stdout, stderr)
      return const_get(COMMANDS[name]).new(name, stdout, stderr).run(arguments) if COMMANDS.key?(name)

      if NOT_PROVIDED.include?(name)
        stderr.puts("simplecov #{name}: fast_rspec does not have this command, `simplecov help` lists those it has")
      else
        stderr.puts("simplecov: unknown command #{name.inspect}", Usage.new(Settings.new(stderr)).all)
      end
      1
    end

    # Reports are in UTF-8. So is what is compared with them, whatever Ruby takes it for without a locale.
    def utf8(text) = text.dup.force_encoding(Encoding::UTF_8)

    # Of the message, for the one line that a command ends with.
    def first_line(error) = error.message.lines.first.to_s.strip
  end
end
