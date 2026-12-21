# frozen_string_literal: true

require 'fast_rspec/rspec/support/source'

module RSpec
  module Expectations
    # Finds the source of the block given to a method, so that `change { x }` can say `x`.
    class BlockSnippetExtractor
      class Error < StandardError
      end

      class TargetNotFoundError < Error
      end

      class AmbiguousTargetError < Error
      end

      attr_reader :proc, :method_name

      # What a description may quote, or nil.
      def self.extract(proc, method_name)
        return unless proc && Support::RubyFeatures.ripper_supported?

        try_extracting_single_line_body_of(proc, method_name)
      end

      # nil when the body spans lines, or cannot be told apart from another block's.
      def self.try_extracting_single_line_body_of(proc, method_name)
        lines = new(proc, method_name).body_content_lines
        lines.first if lines.one?
      rescue Error
        nil
      end

      def initialize(proc, method_name)
        @proc = proc
        @method_name = method_name.to_s
      end

      def body_content_lines
        body_tokens.map(&:string).join.split("\n").map(&:strip).reject(&:empty?)
      end

      private

      def path_and_line = @path_and_line ||= proc.source_location || raise(TargetNotFoundError)

      def source
        @source ||= begin
          path = path_and_line.first
          raise TargetNotFoundError unless File.exist?(path)

          # rspec-core caches the files it has read.
          RSpec.respond_to?(:world) ? RSpec.world.source_from_file(path) : Support::Source.from_file(path)
        end
      end

      # The syntax tree says which call the block belongs to and where its first expression is;
      # only the tokens keep the text, so the body is what lies between the matching braces.
      def body_tokens
        method_ident = calls_with_block.first
        first_expression = locations_in_body(method_ident).first
        following = source.tokens.drop_while { |token| token.location != method_ident.location }.drop(1)
        each_block_body(following) do |body|
          return body if first_expression.nil? || covers?(body, first_expression)
        end
        raise TargetNotFoundError
      end

      def covers?(tokens, location)
        tokens.any? && location.between?(tokens.first.location, tokens.last.location)
      end

      def calls_with_block
        idents = source.nodes_by_line_number[path_and_line[1]].select { |node| named_as_target?(node) }
        idents.select! { |ident| call_of(ident)&.then { |call| call.children.first&.include?(ident) } }
        raise TargetNotFoundError if idents.empty?
        raise AmbiguousTargetError if idents.size > 1

        idents
      end

      def named_as_target?(node) = node.type == :@ident && node.args.first == method_name

      def call_of(ident) = ident.each_ancestor.find { |node| node.type == :method_add_block }

      def locations_in_body(ident) = call_of(ident).children[1].children.last.filter_map(&:location)

      # Yields the body of each outermost `{ }` or `do end`, without its parameters.
      def each_block_body(tokens)
        openers = []
        body = []
        tokens.each do |token|
          if openers.any? && openers.last.closed_by?(token)
            openers.pop
            next body << token if openers.any?

            yield without_parameters(body)
            body = []
          else
            body << token if openers.any?
            openers << token if opener?(token)
          end
        end
      end

      def opener?(token) = token.type == :on_lbrace || (token.type == :on_kw && token.string == 'do')

      def without_parameters(body)
        first = body.index { |token| token.type != :on_sp }
        return body unless first && pipe?(body[first])

        body.drop(first + 1).drop_while { |token| !pipe?(token) }.drop(1)
      end

      def pipe?(token) = token.type == :on_op && token.string == '|'
    end
  end
end
