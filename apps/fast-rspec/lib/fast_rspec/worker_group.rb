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
    # Tests, and servers that they start, make groups too.
    class Own < ThreadGroup; end
    private_constant :KEY, :Own

    class << self
      if RUBY_ENGINE == 'jruby'
        def current = Fiber[KEY] || Thread.__fast_rspec_current.group
      else
        def current = Thread.__fast_rspec_current.group
      end

      # Gives the calling thread, and what it starts from now on, a group.
      def enter = Fiber[KEY] = Own.new.add(Thread.__fast_rspec_current)

      # For a thread that workers share, a library's, while it does something for one of them.
      def within(group)
        thread = Thread.__fast_rspec_current
        before = [thread.group, Fiber[KEY]]
        Fiber[KEY] = group.add(thread)
        yield
      ensure
        before.first.add(thread)
        Fiber[KEY] = before.last
      end

      # Whether the calling thread belongs to a worker other than the one with this group.
      def stranger_to?(group)
        caller = current
        !caller.equal?(group) && Own === caller
      end
    end
  end
end
