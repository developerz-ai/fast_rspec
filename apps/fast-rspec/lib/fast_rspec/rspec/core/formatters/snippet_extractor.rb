# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # Reads the source of a failed expression, all lines of it.
      class SnippetExtractor
        class NoSuchFileError < StandardError
        end

        class NoSuchLineError < StandardError
        end

        class NoExpressionAtLineError < StandardError
        end

        attr_reader :source, :beginning_line_number, :max_line_count

        class << self
          def extract_line_at(file_path, line_number)
            source_from_file(file_path).lines[line_number - 1] || raise(NoSuchLineError)
          end

          def extract_expression_lines_at(file_path, beginning_line_number, max_line_count = nil)
            if max_line_count == 1 || !RSpec::Support::RubyFeatures.ripper_supported?
              return [extract_line_at(file_path, beginning_line_number)]
            end

            new(source_from_file(file_path), beginning_line_number, max_line_count).expression_lines
          end

          def source_from_file(path)
            raise NoSuchFileError unless File.exist?(path)

            RSpec.world.source_from_file(path)
          end

          def least_indentation_from(lines)
            lines.map { |line| line[/^[ \t]*/] }.min
          end
        end

        def initialize(source, beginning_line_number, max_line_count = nil)
          @source = source
          @beginning_line_number = beginning_line_number
          @max_line_count = max_line_count
        end

        def expression_lines
          first, last = expression_range
          last = [last, first + max_line_count - 1].min if max_line_count
          source.lines[(first - 1)..(last - 1)]
        rescue SyntaxError, NoExpressionAtLineError
          [self.class.extract_line_at(source.path, beginning_line_number)]
        end

        private

        # Syntax tree nodes only know where they begin, so the closing `)` or `end` is found by
        # adding lines until one of the brackets left open has been closed.
        def expression_range
          lines = expression_node.filter_map { |node| node.location&.line }
          first, last = lines.minmax
          open_at_first = unclosed_tokens(first, last)
          still_open = open_at_first
          while open_at_first.intersect?(still_open)
            last += 1
            still_open = unclosed_tokens(first, last)
          end
          [first, last]
        end

        def unclosed_tokens(first, last)
          tokens = (first..last).flat_map { |line| source.tokens_by_line_number[line] }
          tokens.each_with_object([]) do |token, unclosed|
            next unclosed << token if token.opening?

            index = unclosed.rindex { |candidate| candidate.closed_by?(token) }
            unclosed.delete_at(index) if index
          end
        end

        # The largest expression containing everything on the line, short of whole statements.
        def expression_node
          nodes = source.nodes_by_line_number[beginning_line_number]
          raise NoExpressionAtLineError if nodes.empty?

          nodes.map { |node| node.each_ancestor.to_a }.reduce(:&).find { |node| outermost?(node) }
        end

        def outermost?(node)
          return true unless node.parent
          return false if node.type.to_s.start_with?('@')

          !(call?(node) && call?(node.parent))
        end

        def call?(node)
          type = node.type.to_s
          type.end_with?('call') || type.start_with?('method_add_')
        end
      end
    end
  end
end
