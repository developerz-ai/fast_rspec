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

    class Method < Region
      SINGLETON = /\A#<Class:(.+)>\z/

      attr_reader :owner, :name

      def initialize(owner:, name:, **)
        super(**)
        @owner = owner
        @name = name
      end

      # "Foo#bar", or "Foo.bar" for a singleton method.
      def to_s
        singleton = owner[SINGLETON, 1]
        singleton ? "#{singleton}.#{name}" : "#{owner}##{name}"
      end
    end
  end
end
