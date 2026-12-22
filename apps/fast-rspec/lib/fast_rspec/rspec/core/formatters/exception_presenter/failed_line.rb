# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      class ExceptionPresenter
        # Finds the source of the expression that failed: the first line of the backtrace that
        # is in the project rather than in a library, or else simply the first.
        class FailedLine
          LOCATION = /(.+?):(\d+)(|:\d+)/

          def initialize(backtrace)
            @backtrace = (backtrace || []).reject { |line| line.start_with?('<internal:') }
          end

          def read
            line = @backtrace.find { |candidate| in_project?(candidate) } || @backtrace.first
            return ['Unable to find matching line from backtrace'] unless line

            path, number = line.match(LOCATION)&.captures
            return ['Unable to infer file and line number from backtrace'] unless path

            snippet(path, number.to_i)
          end

          private

          def in_project?(line)
            path = line[LOCATION, 1]
            return false unless path

            path = File.expand_path(path)
            RSpec.configuration.loaded_spec_files.include?(path) || project_regex.match?(path)
          end

          def project_regex
            @project_regex ||= RSpec.configuration.in_project_source_dir_regex
          end

          def snippet(path, number)
            limit = RSpec.configuration.max_displayed_failure_line_count
            RSpec.world.syntax_highlighter.highlight(SnippetExtractor.extract_expression_lines_at(path, number, limit))
          rescue SnippetExtractor::NoSuchFileError
            ["Unable to find #{path} to read failed line"]
          rescue SnippetExtractor::NoSuchLineError
            ["Unable to find matching line in #{path}"]
          rescue SecurityError
            ['Unable to read failed line']
          end
        end
      end
    end
  end
end
