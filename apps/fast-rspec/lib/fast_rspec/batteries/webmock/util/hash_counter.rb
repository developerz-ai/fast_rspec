# frozen_string_literal: true

module WebMock
  module Util
    # Counts keys and remembers which was touched last. Requests may come from any thread.
    class HashCounter
      attr_accessor :hash

      def initialize
        @hash = Hash.new(0)
        @keys = {}
        @lock = Mutex.new
      end

      # Keeps a copy of the key, as a caller may reuse its body's buffer, and returns that copy.
      def put(key, count = 1)
        @lock.synchronize do
          kept = @keys[key] || key.dup.then { |copy| @keys[copy] = copy }
          @hash[kept] = (@hash.delete(kept) || 0) + count # deleted first, so the latest is last
          kept
        end
      end

      def get(key) = @lock.synchronize { @hash[key] }

      # The block may be a user's, and make requests of its own.
      def select(&block)
        @lock.synchronize { @hash.dup }.select(&block) if block
      end

      # Least recently put first.
      def each(&)
        @lock.synchronize { @hash.to_a }.each(&)
      end
    end
  end
end
