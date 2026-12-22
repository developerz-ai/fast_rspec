# frozen_string_literal: true

module VCR
  # While one hook handles a request, the hooks of the libraries underneath stand back.
  class LibraryHooks
    def initialize
      # Per ThreadGroup: a pool's workers each have one, and must not switch off each other's.
      @exclusive = {}.compare_by_identity
      @lock = Mutex.new
    end

    def exclusive_hook = @lock.synchronize { @exclusive[Thread.current.group] }

    def exclusive_hook=(hook)
      @lock.synchronize do
        hook ? @exclusive[Thread.current.group] = hook : @exclusive.delete(Thread.current.group)
      end
    end

    def disabled?(hook)
      exclusive = exclusive_hook
      !exclusive.nil? && exclusive != hook
    end

    def exclusively_enabled(hook)
      self.exclusive_hook = hook
      yield
    ensure
      self.exclusive_hook = nil
    end
  end
end
