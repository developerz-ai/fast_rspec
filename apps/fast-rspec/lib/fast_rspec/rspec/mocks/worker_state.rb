# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'

module RSpec
  module Mocks
    # What would be global if one process ran one example at a time. In the thread pool every
    # worker needs its own, while threads started by an example have to see that example's: a
    # new thread joins its creator's ThreadGroup, so the state hangs on the group.
    class WorkerState
      CREATION_MUTEX = Support::Mutex.new
      private_constant :CREATION_MUTEX

      attr_accessor :partial_double_verification_suppressed

      def initialize
        @spaces = [] # one per open scope; nil until something is mocked in it
        @partial_double_verification_suppressed = false
      end

      # Most examples mock nothing, so a scope gets its space on first use.
      def enter_scope
        @spaces.push(nil)
      end

      def leave_scope
        @spaces.pop
      end

      def used_space = @spaces.last

      def space = @spaces.last || create_space

      class << self
        def current
          Thread.current.group.instance_variable_get(:@rspec_mocks) ||
            ThreadGroup::Default.instance_variable_get(:@rspec_mocks)
        end

        # The runner gives each of its threads a group.
        def isolate_worker_thread
          group = Thread.current.group
          attach_to(group) unless group.equal?(ThreadGroup::Default) || group.instance_variable_defined?(:@rspec_mocks)
        end

        def attach_to(group)
          group.instance_variable_set(:@rspec_mocks, new)
        end
      end

      private

      # Threads of one example may get here together.
      def create_space
        CREATION_MUTEX.synchronize do
          @spaces.each_index.reduce(ROOT_SPACE) { |outer, index| @spaces[index] ||= outer.new_scope }
        end
      end
    end
    private_constant :WorkerState
    WorkerState.attach_to(ThreadGroup::Default)
  end
end
