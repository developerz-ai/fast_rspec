# frozen_string_literal: true

module RSpec
  module Support
    class HunkGenerator
      # One `@@` section: changes that share their context lines.
      class Hunk
        CONTEXT_LINES = 3

        attr_reader :changes, :old_start, :old_end, :new_start, :new_end

        # The ranges are inclusive; an end just before its start means no lines.
        def initialize(old_lines, new_lines, change)
          @old_lines = old_lines
          @new_lines = new_lines
          @changes = [change]
          before = [CONTEXT_LINES, change.removed.begin].min
          after = [CONTEXT_LINES, old_lines.size - change.removed.end].min
          @old_start = change.removed.begin - before
          @new_start = change.inserted.begin - before
          @old_end = change.removed.end - 1 + after
          @new_end = change.inserted.end - 1 + after
        end

        def overlaps?(earlier)
          old_start - earlier.old_end <= 1 || new_start - earlier.new_end <= 1
        end

        # Extends this hunk backwards over an earlier one.
        def merge(earlier)
          @old_start = earlier.old_start
          @new_start = earlier.new_start
          @changes = earlier.changes + @changes
        end

        def to_s
          lines = ["@@ -#{range(@old_lines, old_start, old_end)} +#{range(@new_lines, new_start, new_end)} @@"]
          lines.map! { |header| header.encode(encoding) }
          (lines + body).join("\n".encode(encoding))
        end

        private

        def body
          position = old_start
          lines = changes.flat_map do |change|
            context = position...change.removed.begin
            position = change.removed.end
            marked(' ', @old_lines, context) + marked('-', @old_lines, change.removed) +
              marked('+', @new_lines, change.inserted)
          end
          lines + marked(' ', @old_lines, position..old_end)
        end

        def marked(sign, lines, range)
          sign = sign.encode(encoding)
          range.map { |index| sign + lines[index].chomp }
        end

        # `start,count`, or just the last line's number when there is at most one line.
        def range(lines, first, last)
          return '0,0' if lines.empty? || lines == ['']

          count = last - first + 1
          count > 1 ? "#{first + 1},#{count}" : (last + 1).to_s
        end

        def encoding = (@old_lines.first || @new_lines.first || '').encoding
      end
    end
  end
end
