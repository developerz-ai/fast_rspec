# frozen_string_literal: true

module RSpec
  module Support
    # Gem-style version ordering without loading RubyGems: 1.2.3.rc1 < 1.2.3 == 1.2.3.0.
    class ComparableVersion
      include Comparable

      attr_reader :string

      def initialize(string)
        @string = string
      end

      def <=>(other)
        other = self.class.new(other) unless other.is_a?(self.class)

        [segments.size, other.segments.size].max.times do |index|
          order = compare_segments(segments[index] || 0, other.segments[index] || 0)
          return order unless order.zero?
        end
        0
      end

      def segments
        @segments ||= string.scan(/\d+|[a-z]+/i).map { |part| part.match?(/\A\d/) ? part.to_i : part }
      end

      private

      # A word marks a prerelease, so it sorts below any number.
      def compare_segments(mine, theirs)
        return mine <=> theirs if mine.instance_of?(theirs.class)

        mine.is_a?(String) ? -1 : 1
      end
    end
  end
end
