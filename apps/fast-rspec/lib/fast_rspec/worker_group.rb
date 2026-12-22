# frozen_string_literal: true

module FastRspec
  # The ThreadGroup that stands for the worker thread a piece of code belongs to. Ruby has no
  # "parent thread", but a new thread joins its creator's group. A fiber on JRuby has a thread of
  # its own, which joins none. There a fiber's storage tells: fibers and threads inherit it.
  module WorkerGroup
    KEY = :fast_rspec_worker_group
    private_constant :KEY

    class << self
      if RUBY_ENGINE == 'jruby'
        def current = Fiber[KEY] || Thread.current.group
      else
        def current = Thread.current.group
      end

      # Gives the calling thread, and what it starts from now on, a group.
      def enter = Fiber[KEY] = ThreadGroup.new.add(Thread.current)
    end
  end
end
