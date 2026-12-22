# frozen_string_literal: true

module FastRspec
  module Runner
    # On JRuby two threads can wait for each other for ever without either being at fault. Autoloading
    # locks the constant and then the file; requiring that file locks the file and then, one by
    # one, the constants it defines. Nothing but an exception gets a thread out of there, so the
    # test that it runs fails, and passes once it runs again, alone.
    module Deadlocks
      # Seconds without news from any worker before it is worth looking for one.
      PATIENCE = 1

      MESSAGE = 'deadlock: this thread and another one would have waited for each other for ever. On JRuby that ' \
                'happens to threads that autoload and require the same file at the same time.'

      class << self
        def expected? = RUBY_ENGINE == 'jruby'

        # Raises in one of these threads if it is in a deadlock: once it has let go, the others get
        # what they are waiting for. It has to be one that waits for the file, as the exception
        # does not reach those that are blocked by a constant.
        def break_up(threads)
          require 'jruby'
          machine = java.lang.management.ManagementFactory.thread_mx_bean
          waiting = machine.find_deadlocked_threads.to_a.select do |id|
            machine.get_thread_info(id)&.thread_state == java.lang.Thread::State::WAITING
          end
          victim = threads.find { |thread| waiting.include?(JRuby.reference(thread).native_thread.thread_id) }
          victim&.raise(ThreadError, MESSAGE)
        end
      end
    end
  end
end
