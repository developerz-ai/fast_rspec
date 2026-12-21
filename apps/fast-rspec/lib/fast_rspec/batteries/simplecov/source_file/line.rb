# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # One line. `coverage` is its hit count, or nil when there is nothing to run on it.
    class Line
      attr_reader :src, :line_number, :coverage, :skipped
      alias source src
      alias line line_number
      alias number line_number

      def initialize(src, line_number, coverage)
        raise ArgumentError, 'Only String accepted for source' unless src.is_a?(String)
        raise ArgumentError, 'Only Integer accepted for line_number' unless line_number.is_a?(Integer)
        unless coverage.nil? || coverage.is_a?(Integer)
          raise ArgumentError, 'Only Integer and nil accepted for coverage'
        end

        @src = src
        @line_number = line_number
        @coverage = coverage
        @skipped = false
      end

      def missed? = !skipped && coverage&.zero? ? true : false
      def covered? = !skipped && coverage&.positive? ? true : false
      def never? = !skipped && coverage.nil?
      def skipped? = skipped

      # Inside a :nocov: block.
      def skipped!
        @skipped = true
      end

      def status
        return 'skipped' if skipped
        return 'never' if coverage.nil?

        coverage.zero? ? 'missed' : 'covered'
      end
    end
  end
end
