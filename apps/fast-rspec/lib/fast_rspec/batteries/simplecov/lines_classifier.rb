# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Guesses what Ruby's Coverage would say about the lines of a file that was never loaded.
  class LinesClassifier
    RELEVANT = 0
    NOT_RELEVANT = nil

    WHITESPACE_OR_COMMENT_LINE = /\A\s*(?:#|\z)/

    class << self
      # Bytes that are not valid in the line's encoding cannot be matched; such a line is code.
      # Every line of every file comes through here, and few have a colon.
      def no_cov_line?(line) = line.include?(':') && line.valid_encoding? && no_cov_line.match?(line)

      def whitespace_line?(line) = line.valid_encoding? && WHITESPACE_OR_COMMENT_LINE.match?(line)

      def no_cov_line
        token = ::SimpleCov.current_nocov_token
        return @no_cov_line if @token == token

        @token = token
        @no_cov_line = /\A\s*#\s*:#{token}:/
      end
    end

    def classify(lines)
      lines = lines.to_a
      disabled = Directive.disabled_ranges(lines).fetch(:line)
      skipping = false
      lines.each_with_index.map do |line, index|
        skipping = !skipping if (mark = self.class.no_cov_line?(line))
        next NOT_RELEVANT if mark || skipping || self.class.whitespace_line?(line)

        disabled.any? { |range| range.cover?(index + 1) } ? NOT_RELEVANT : RELEVANT
      end
    end
  end
end
