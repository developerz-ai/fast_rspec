# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # A range of lines with a hit count of its own.
    class Region
      attr_reader :start_line, :end_line, :coverage

      def initialize(start_line:, end_line:, coverage:)
        @start_line = start_line
        @end_line = end_line
        @coverage = coverage
        @skipped = false
      end

      def covered? = !skipped? && coverage.positive?
      def missed? = !skipped? && coverage.zero?
      def skipped? = @skipped

      def skipped!
        @skipped = true
      end

      def overlaps_with?(line_range) = start_line <= line_range.end && end_line >= line_range.begin
    end

    # One arm of a condition: :then, :else, :when, :in, :body, ...
    class Branch < Region
      attr_reader :type

      def initialize(inline:, type:, **)
        super(**)
        @inline = inline
        @type = type
      end

      # On the same line as its condition.
      def inline? = @inline

      # Shown next to what leads into it: the condition, or the `else` or `when` line above.
      def report_line = inline? ? start_line : start_line - 1

      def report = [type, coverage]
    end

    # +info+ is Coverage's key: owner, name, start line and column, end line and column. Methods
    # made in C have no lines, and nothing to cover.
    class Method < Region
      attr_reader :source_file, :class_name, :method_name, :start_col, :end_col

      def initialize(source_file, info, coverage)
        @source_file = source_file
        @class_name, @method_name, start_line, @start_col, end_line, @end_col = info
        super(start_line: start_line, end_line: end_line, coverage: coverage)
        skipped! if lines.empty?
      end

      def lines
        start_line && end_line ? source_file.lines[(start_line - 1)..(end_line - 1)] || [] : []
      end

      def overlaps_with?(line_range) = start_line && end_line ? super : false

      # "Foo#bar", for singleton methods too.
      def to_s = "#{class_name}##{method_name}"
    end
  end
end
