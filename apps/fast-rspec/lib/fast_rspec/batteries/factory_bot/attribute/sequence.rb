# frozen_string_literal: true

module FactoryBot
  class Attribute
    # The next value of a global sequence.
    class Sequence < Attribute
      def initialize(name, sequence, transient)
        super(name, transient)
        @sequence = sequence
      end

      def to_proc
        sequence = @sequence
        -> { FactoryBot.generate(sequence) }
      end
    end
  end
end
