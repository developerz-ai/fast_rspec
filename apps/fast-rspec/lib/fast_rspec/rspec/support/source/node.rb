# frozen_string_literal: true

require 'fast_rspec/rspec/support/source'

module RSpec
  module Support
    class Source
      # A Ripper s-expression that knows its parent. Enumerates itself and its descendants,
      # nearest first.
      class Node
        include Enumerable

        attr_reader :sexp, :parent

        def self.sexp?(array) = array.is_a?(Array) && array.first.is_a?(Symbol)

        def initialize(ripper_sexp, parent = nil)
          @sexp = ripper_sexp.freeze
          @parent = parent
        end

        def type = sexp.first

        def args = @args ||= raw_args.map { |arg| wrap(arg) }.freeze

        def children = @children ||= args.grep(Node).freeze

        def location = @location ||= args.grep(Location).first

        def each
          return to_enum(__method__) unless block_given?

          pending = [self]
          while (node = pending.shift)
            yield node
            pending.concat(node.children)
          end
        end

        def each_ancestor
          return to_enum(__method__) unless block_given?

          node = self
          yield node while (node = node.parent)
        end

        def inspect = "#<#{self.class} #{type}>"

        private

        def raw_args = sexp.drop(1)

        def wrap(arg)
          if Node.sexp?(arg) then Node.new(arg, self)
          elsif Location.location?(arg) then Location.new(*arg)
          elsif arg.is_a?(Array) then ExpressionSequenceNode.new(arg, self)
          else arg
          end
        end
      end

      # Ripper leaves lists of expressions as bare arrays; this gives them a type.
      class ExpressionSequenceNode < Node
        def type = :_expression_sequence

        private

        def raw_args = sexp
      end
    end
  end
end
