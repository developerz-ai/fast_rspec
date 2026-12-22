# frozen_string_literal: true

require 'fast_rspec/rspec/support/source'

module RSpec
  module Support
    class Source
      # A Ripper lexer token that can tell which later token closes it.
      class Token
        CLOSING_TYPES = {
          on_lbracket: :on_rbracket, on_lparen: :on_rparen,
          on_lbrace: :on_rbrace, on_heredoc_beg: :on_heredoc_end
        }.freeze
        CLOSING_KEYWORDS = { 'def' => 'end', 'do' => 'end' }.freeze
        private_constant :CLOSING_TYPES, :CLOSING_KEYWORDS

        attr_reader :token

        def self.tokens_from_ripper_tokens(ripper_tokens) = ripper_tokens.map { |token| new(token) }.freeze

        def initialize(ripper_token)
          @token = ripper_token.freeze
        end

        def location = @location ||= Location.new(*token[0])
        def type = token[1]
        def string = token[2]

        def ==(other) = token == other.token
        alias eql? ==

        def hash = token.hash

        def inspect = "#<#{self.class} #{type} #{string.inspect}>"

        def keyword? = type == :on_kw

        def equals_operator? = type == :on_op && string == '='

        def opening? = CLOSING_TYPES.key?(type) || (keyword? && CLOSING_KEYWORDS.key?(string))

        def closed_by?(other)
          return other.type == CLOSING_TYPES[type] unless keyword?

          other.string == CLOSING_KEYWORDS[string] || endless_def_opened_by?(other)
        end

        private

        # `def foo = bar`: from the `=` on there is nothing left to close.
        def endless_def_opened_by?(other)
          string == 'def' && other.equals_operator? && location.line == other.location.line
        end
      end
    end
  end
end
