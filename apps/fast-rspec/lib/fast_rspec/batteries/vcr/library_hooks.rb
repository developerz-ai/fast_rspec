# frozen_string_literal: true

require 'fast_rspec/worker_group'

module VCR
  # While one hook handles a request, the hooks of the libraries underneath stand back.
  class LibraryHooks
    def initialize
      # Per worker of a pool: they must not switch off each other's.
      @exclusive = {}.compare_by_identity
      @lock = Mutex.new
    end

    def exclusive_hook = @lock.synchronize { @exclusive[FastRspec::WorkerGroup.current] }

    def exclusive_hook=(hook)
      group = FastRspec::WorkerGroup.current
      @lock.synchronize { hook ? @exclusive[group] = hook : @exclusive.delete(group) }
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
