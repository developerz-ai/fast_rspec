# frozen_string_literal: true

module RSpec
  module Support
    class Source
      Location = Struct.new(:line, :column) do
        include Comparable

        def self.location?(array)
          array.is_a?(Array) && array.size == 2 && array.all?(Integer)
        end

        def <=>(other) = to_a <=> other.to_a
      end
    end
  end
end
