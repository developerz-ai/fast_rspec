# frozen_string_literal: true

module RSpec
  module Core
    # Insertion-ordered set, so that loading RSpec does not load the stdlib's.
    class Set
      include Enumerable

      def initialize(array = [])
        @members = {}
        merge(array)
      end

      def empty? = @members.empty?

      def include?(key) = @members.key?(key)

      def each(&)
        @members.each_key(&)
        self
      end

      def <<(key)
        @members[key] = true
        self
      end

      def merge(values)
        values.each { |value| self << value }
        self
      end

      def delete(key) = @members.delete(key)

      def clear
        @members.clear
        self
      end
    end
  end
end
