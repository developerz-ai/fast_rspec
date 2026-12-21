# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/encoded_string'

module RSpec
  module Support
    # A source file as lines, Ripper tokens and syntax nodes, for quoting code in failures.
    class Source
      autoload :Location,               'fast_rspec/rspec/support/source/location'
      autoload :Node,                   'fast_rspec/rspec/support/source/node'
      autoload :ExpressionSequenceNode, 'fast_rspec/rspec/support/source/node'
      autoload :Token,                  'fast_rspec/rspec/support/source/token'

      # Captured before any spec can stub them.
      class File
        READ = ::File.method(:read)
        EXPAND_PATH = ::File.method(:expand_path)

        def self.read(...) = READ.call(...)
        def self.expand_path(...) = EXPAND_PATH.call(...)
      end

      attr_reader :source, :path

      def self.from_file(path) = new(File.read(path), path)

      def initialize(source_string, path = nil)
        @source = EncodedString.new(source_string, Encoding.default_external)
        @path = path ? File.expand_path(path) : '(string)'
      end

      def lines = @lines ||= source.split("\n")

      def ast
        @ast ||= begin
          require 'ripper'
          Node.new(Ripper.sexp(source) || raise(SyntaxError))
        end
      end

      def tokens
        @tokens ||= begin
          require 'ripper'
          Token.tokens_from_ripper_tokens(Ripper.lex(source))
        end
      end

      def nodes_by_line_number = @nodes_by_line_number ||= by_line_number(ast.select(&:location))

      def tokens_by_line_number = @tokens_by_line_number ||= by_line_number(tokens)

      def inspect = "#<#{self.class} #{path}>"

      private

      def by_line_number(items)
        items.group_by { |item| item.location.line }.tap { |lines| lines.default = [].freeze }
      end
    end
  end
end
