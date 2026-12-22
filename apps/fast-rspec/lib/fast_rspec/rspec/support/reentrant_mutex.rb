# frozen_string_literal: true

module RSpec
  module Support
    # A mutex its owner may lock again. (Monitor would do, but is a require users would notice
    # missing from their own code.)
    class ReentrantMutex < ::Mutex
      # As for Support::Mutex.
      define_singleton_method(:new, ::Mutex.method(:new).unbind.bind(self))

      def synchronize = owned? ? yield : super
    end
  end
end
