# frozen_string_literal: true

module FactoryBot
  class Attribute
    # The user's own block.
    class Dynamic < Attribute
      attr_reader :block

      def initialize(name, transient, block)
        super(name, transient)
        @block = block
      end

      def to_proc
        block = @block
        takes_evaluator = [1, -1, -2].include?(block.arity)
        lambda do
          value = takes_evaluator ? instance_exec(self, &block) : instance_exec(&block)
          ::Kernel.raise SequenceAbuseError if FactoryBot::Sequence === value

          value
        end
      end
    end
  end
end
