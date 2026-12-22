# frozen_string_literal: true

module FactoryBot
  # Sequences written inside factories and traits, found by URI. Every definition looks its
  # own up, so a scan would make loading quadratic in the number of factories.
  class InlineSequences
    include Enumerable

    def initialize
      @sequences = []
      @by_uri = {}
      @indexed = 0
      @lock = Mutex.new
    end

    def <<(sequence)
      @sequences << sequence
      self
    end

    def each(&) = @sequences.each(&)

    def at(uri)
      @lock.synchronize { index_added } if @indexed < @sequences.size
      @by_uri[uri]
    end

    private

    # Sequences added meanwhile, from another thread, wait for the next lookup.
    def index_added
      added = @sequences.drop(@indexed)
      added.each do |sequence|
        sequence.uri_manager.uri_list.each { |uri| @by_uri[uri] ||= sequence }
      end
      @indexed += added.size
    end
  end
end
