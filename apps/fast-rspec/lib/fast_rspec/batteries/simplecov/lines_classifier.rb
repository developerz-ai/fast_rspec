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
        token = ::SimpleCov.nocov_token
        return @no_cov_line if @token == token

        @token = token
        @no_cov_line = /\A\s*#\s*:#{token}:/
      end
    end

    def classify(lines)
      skipping = false
      lines.map do |line|
        if self.class.no_cov_line?(line)
          skipping = !skipping
          NOT_RELEVANT
        else
          skipping || self.class.whitespace_line?(line) ? NOT_RELEVANT : RELEVANT
        end
      end
    end
  end
end
