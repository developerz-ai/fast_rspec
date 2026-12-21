# frozen_string_literal: true

require 'delegate'

module VCR
  # Another thread's cassette: usable, but only its owner may eject it.
  class LinkedCassette < SimpleDelegator
    class CassetteList
      include Enumerable

      def initialize(cassettes, linked_cassettes)
        @cassettes = cassettes
        @linked_cassettes = linked_cassettes
      end

      def each(&)
        @linked_cassettes.each { |cassette| yield wrap(cassette) }
        @cassettes.each(&)
      end

      def last
        return @cassettes.last unless @cassettes.empty?

        cassette = @linked_cassettes.last
        wrap(cassette) if cassette
      end

      def size = @cassettes.size + @linked_cassettes.size

      private

      def wrap(cassette) = cassette.linked? ? cassette : LinkedCassette.new(cassette)
    end

    def self.list(cassettes, linked_cassettes) = CassetteList.new(cassettes, linked_cassettes)

    def eject(*)
      raise Errors::EjectLinkedCassetteError, 'cannot eject a cassette inserted by a parent thread'
    end

    def linked? = true
  end
end
