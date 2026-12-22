# frozen_string_literal: true

class Thread
  class << self
    # @private
    # For our own code, which goes on while a test has replaced `Thread.current`.
    alias __fast_rspec_current current
  end
end

module FastRspec # rubocop:disable Style/OneClassPerFile -- the alias is for this module
  # The ThreadGroup that stands for the worker thread a piece of code belongs to. Ruby has no
  # "parent thread", but a new thread joins its creator's group. A fiber on JRuby has a thread of
  # its own, which joins none. There a fiber's storage tells: fibers and threads inherit it.
  module WorkerGroup
    KEY = :fast_rspec_worker_group
    private_constant :KEY

    class << self
      if RUBY_ENGINE == 'jruby'
        def current = Fiber[KEY] || Thread.__fast_rspec_current.group
      else
        def current = Thread.__fast_rspec_current.group
      end

      # Gives the calling thread, and what it starts from now on, a group.
      def enter = Fiber[KEY] = ThreadGroup.new.add(Thread.__fast_rspec_current)
    end
  end
end
