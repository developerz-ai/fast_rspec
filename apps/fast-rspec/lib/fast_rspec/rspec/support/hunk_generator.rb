# frozen_string_literal: true

module RSpec
  module Support
    # Compares two texts line by line and groups the changes, with their surrounding context,
    # into unified-diff hunks.
    class HunkGenerator
      autoload :Hunk,        'fast_rspec/rspec/support/hunk_generator/hunk'
      autoload :LineMatcher, 'fast_rspec/rspec/support/hunk_generator/line_matcher'

      # Consecutive removed lines of the old text replaced by consecutive inserted lines of the
      # new one. Either range may be empty.
      Change = Struct.new(:removed, :inserted)

      def initialize(actual, expected)
        @old_lines = lines_of(expected)
        @new_lines = lines_of(actual)
      end

      def hunks
        @hunks ||= changes.map { |change| Hunk.new(@old_lines, @new_lines, change) }
      end

      private

      def lines_of(text) = text.split("\n").map!(&:chomp)

      # Whatever lies between two matching lines is a change.
      def changes
        old_index = new_index = 0
        matches = LineMatcher.new(@old_lines, @new_lines).pairs << [@old_lines.size, @new_lines.size]
        matches.filter_map do |old_match, new_match|
          change = Change.new(old_index...old_match, new_index...new_match)
          old_index = old_match + 1
          new_index = new_match + 1
          change unless change.removed.none? && change.inserted.none?
        end
      end
    end
  end
end
