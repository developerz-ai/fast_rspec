# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # The line ranges a source leaves out: `# simplecov:disable` directives, per criterion, and
    # `# :nocov:` blocks, for all of them.
    class SkipChunks
      @nocov_warned = Set.new

      class << self
        attr_reader :nocov_warned
      end

      def initialize(filename, src)
        @filename = filename
        @ruby = Directive::Template.ruby_lines(filename, src)
      end

      def ranges(criterion) = nocov_ranges + directive_ranges.fetch(criterion)

      private

      def directive_ranges = @directive_ranges ||= Directive.disabled_ranges(@ruby)

      # An unclosed block reaches the end of the file.
      def nocov_ranges
        @nocov_ranges ||= begin
          marks = @ruby.each_index.select { |index| LinesClassifier.no_cov_line?(@ruby[index]) }.map(&:succ)
          warn_about_nocov(marks.first) if marks.any?
          marks.each_slice(2).map { |first, last| first..(last || @ruby.size) }
        end
      end

      def warn_about_nocov(line_number)
        return unless SkipChunks.nocov_warned.add?(@filename)

        warn "#{@filename}:#{line_number}: [DEPRECATION] `# :#{::SimpleCov.current_nocov_token}:` is deprecated and " \
             'will be removed in a future release. ' \
             'Replace with `# simplecov:disable` / `# simplecov:enable` block comments.'
      end
    end
  end
end
