# frozen_string_literal: true

module FastRspec
  module Isolation
    # Threads that a library keeps for everybody belong to the worker that happened to start them. What
    # Active Job's async adapter, `load_async` or a future gives to those of concurrent-ruby is
    # therefore done in the name of the worker that gave it: with its databases, its keys in Redis and
    # its stubs.
    #
    # Only worker threads share any.
    module Executors
      module Post
        def post(*, &task) = super(*, &Executors.hand_over(task))
      end

      # What is to be done later comes from the thread that looks at the clock.
      module Schedule
        def initialize(delay, opts = {}, &task) = super(delay, opts, &Executors.hand_over(task))
      end

      class << self
        def applies?
          Isolation.enabled?(:executors) && FastRspec.configuration.pool != :fork && defined?(::Concurrent)
        end

        def prepare
          require 'concurrent/executors'
          require 'concurrent/scheduled_task'
          ::Concurrent::RubyExecutorService.prepend(Post)
          ::Concurrent::JavaExecutorService.prepend(Post) if defined?(::Concurrent::JavaExecutorService)
          ::Concurrent::ScheduledTask.prepend(Schedule)
        end

        def boot(_id) = nil
        def release(_id) = nil

        def hand_over(task)
          return unless task

          group = WorkerGroup.current
          proc { |*args| WorkerGroup.within(group) { task.call(*args) } }
        end
      end
    end
  end
end
