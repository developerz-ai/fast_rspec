# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'
require 'fast_rspec/worker_group'

module RSpec
  module Mocks
    # What would be global if one process ran one example at a time. In the thread pool every
    # worker needs its own, while threads started by an example have to see that example's. So
    # the state hangs on the worker's group.
    class WorkerState
      # Classes, constants, ENV and nil belong to all workers. Two that replace the same method at the
      # same time would restore it in the wrong order, and one replacement would stay for good. So
      # only one worker at a time may replace anything of theirs, until its example is over. There
      # is one claim for all of them: with one for each, two workers could wait for each other.
      class Claim
        # Seconds between looks at whether the holder still lives. One whose thread was ended
        # in the middle of an example cannot give anything back.
        PATIENCE = 0.5

        def initialize
          @mutex = Support::Mutex.new
          @given_back = Thread::ConditionVariable.new
        end

        def take(worker)
          @mutex.synchronize do
            @given_back.wait(@mutex, PATIENCE) while @holder&.alive? && !@holder.equal?(worker)
            @holder = worker
          end
        end

        def give_back(worker)
          @mutex.synchronize do
            next unless @holder.equal?(worker)

            @holder = nil
            @given_back.signal
          end
        end
      end

      CREATION_MUTEX = Support::Mutex.new
      CLAIM = Claim.new
      private_constant :Claim, :CREATION_MUTEX, :CLAIM

      attr_accessor :partial_double_verification_suppressed

      # `thread` is the worker's own, if it is one of several.
      def initialize(thread = nil)
        @thread = thread
        @spaces = [] # one per open scope; nil until something is mocked in it
        @partial_double_verification_suppressed = false
      end

      # Most examples mock nothing, so a scope gets its space on first use.
      def enter_scope
        @spaces.push(nil)
      end

      def leave_scope
        @spaces.pop
        return unless @claimed && @spaces.empty?

        @claimed = false
        CLAIM.give_back(self)
      end

      # Before something is replaced that other workers use as well.
      def claim_what_is_shared
        return if @claimed || @thread.nil? || @spaces.empty?

        CLAIM.take(self)
        @claimed = true
      end

      def alive? = @thread.alive?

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
          group.instance_variable_set(:@rspec_mocks, new(thread))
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
