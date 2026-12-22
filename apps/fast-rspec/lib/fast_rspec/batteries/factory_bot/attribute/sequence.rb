# frozen_string_literal: true

module FactoryBot
  class Attribute
    # The next value of a global sequence.
    class Sequence < Attribute
      def initialize(name, sequence, ignored)
        super(name, ignored)
        @sequence = sequence
      end

      def to_proc
        sequence = @sequence
        -> { FactoryBot.generate(sequence) }
      end
    end
  end
end
