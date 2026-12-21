# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'

module RSpec
  module Support
    # A mutex its owner may lock again. (Monitor would do, but is a require users would notice
    # missing from their own code.)
    class ReentrantMutex
      def initialize
        @mutex = Mutex.new
      end

      def synchronize(&)
        @mutex.owned? ? yield : @mutex.synchronize(&)
      end
    end
  end
end
