# frozen_string_literal: true

module WebMock
  module Util
    # Counts keys and remembers which was touched last. Requests may come from any thread.
    class HashCounter
      attr_accessor :hash

      def initialize
        @hash = Hash.new(0)
        @lock = Mutex.new
      end

      def put(key, count = 1)
        @lock.synchronize do
          @hash[key] = (@hash.delete(key) || 0) + count # deleted first, so the latest is last
        end
      end

      def get(key) = @lock.synchronize { @hash[key] }

      def select(&block)
        @lock.synchronize { @hash.select(&block) } if block
      end

      # Least recently put first.
      def each(&)
        @lock.synchronize { @hash.to_a }.each(&)
      end
    end
  end
end
