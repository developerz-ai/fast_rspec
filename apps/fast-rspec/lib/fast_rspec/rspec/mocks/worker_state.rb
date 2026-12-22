# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/claims'
require 'fast_rspec/rspec/support/mutex'
require 'fast_rspec/worker_group'

module RSpec
  module Mocks
    # What would be global if one process ran one example at a time. In the thread pool every
    # worker needs its own, while threads started by an example have to see that example's. So
    # the state hangs on the worker's group.
    class WorkerState
      CREATION_MUTEX = Support::Mutex.new
      CLAIMS = Claims.new
      private_constant :CREATION_MUTEX, :CLAIMS

      attr_accessor :partial_double_verification_suppressed

      # `thread` is the worker's own, if it is one of several.
      def initialize(group, thread)
        @group = group
        @thread = thread
        @spaces = [] # one per open scope; nil until something is mocked in it
        @partial_double_verification_suppressed = false
      end

      # Most examples mock nothing, so a scope gets its space on first use.
      def enter_scope
        CLAIMS.clean_up_after_the_dead if @spaces.empty?
        @spaces.push(nil)
      end

      def leave_scope
        @spaces.pop
        return unless @claimed && @spaces.empty?

        @claimed = false
        CLAIMS.give_back(self)
      end

      # Before methods of an object, or a constant, are replaced: other workers may be about to do so as well.
      # Classes, constants and other `things` that all use are one, as most examples that need two
      # of them would otherwise have to wait for each other.
      def claim(thing = Module)
        return if @thread.nil? || @spaces.empty?

        CLAIMS.take(thing, self)
        @claimed = true
      end

      # Whether the calling thread runs an example of another worker, for which nothing is replaced.
      def stranger_calls? = !@thread.nil? && FastRspec::WorkerGroup.stranger_to?(@group)

      def alive? = @thread.alive?

      def restore_everything = @spaces.compact.reverse_each(&:reset_all)

      def used_space = @spaces.last

      def space = @spaces.last || create_space

      class << self
        def current
          FastRspec::WorkerGroup.current.instance_variable_get(:@rspec_mocks) ||
            ThreadGroup::Default.instance_variable_get(:@rspec_mocks)
        end

        # The runner gives each of its threads a group.
        def isolate_worker_thread
          group = FastRspec::WorkerGroup.current
          return if group.equal?(ThreadGroup::Default) || group.instance_variable_defined?(:@rspec_mocks)

          attach_to(group, Thread.__fast_rspec_current)
        end

        def attach_to(group, thread = nil)
          group.instance_variable_set(:@rspec_mocks, new(group, thread))
        end
      end

      private

      # Threads of one example may get here together.
      def create_space
        CREATION_MUTEX.synchronize do
          Mocks.load_basics
          outer = ROOT_SPACE
          @spaces.each_index { |index| outer = @spaces[index] ||= outer.new_scope }
          outer
        end
      end
    end
    private_constant :WorkerState
    WorkerState.attach_to(ThreadGroup::Default)
  end
end
