# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # The lines around a failure as HTML, highlighted if CodeRay is installed.
      class HtmlSnippetExtractor
        LINES_BEFORE = 2
        LINES_AFTER = 2

        # @private
        module NullConverter
          def self.convert(code)
            %(#{code}\n<span class="comment"># Install the coderay gem to get syntax highlighting</span>)
          end
        end

        # @private
        module CoderayConverter
          def self.convert(code)
            CodeRay.scan(code, :ruby).html(line_numbers: false)
          end
        end

        # rubocop:disable-next Style/ClassVars -- upstream's suite swaps this variable
        @@converter = begin
          require 'coderay'
          require_relative 'syntax_highlighter'
          SyntaxHighlighter.attempt_to_add_rspec_terms_to_coderay_keywords
          CoderayConverter
        rescue LoadError
          NullConverter
        end

        def snippet(backtrace)
          code, line = snippet_for(backtrace[0])
          post_process(@@converter.convert(code), line)
        end

        # @private
        def snippet_for(error_line)
          match = error_line.to_s.match(/(.*):(\d+)/)
          return ["# Couldn't get snippet for #{error_line}", 1] unless match

          line = match[2].to_i
          [lines_around(match[1], line), line]
        end

        # @private
        def lines_around(file, line)
          return "# Couldn't get snippet for #{file}" unless File.file?(file)

          first = [0, line - 1 - LINES_BEFORE].max
          File.read(file).split("\n")[first..(line - 1 + LINES_AFTER)].join("\n")
        rescue SecurityError
          "# Couldn't get snippet for #{file}"
        end

        # @private
        def post_process(highlighted, offending_line)
          highlighted.split("\n").each_with_index.map do |code, index|
            line = "<span class=\"linenum\">#{offending_line - LINES_BEFORE + index}</span>#{code}"
            index == LINES_BEFORE ? "<span class=\"offending\">#{line}</span>" : line
          end.join("\n")
        end
      end
    end
  end
end
