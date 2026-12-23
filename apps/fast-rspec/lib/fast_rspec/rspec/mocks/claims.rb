# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'

module RSpec
  module Mocks
    # Who has replaced something of what, among the workers of the thread pool. Two that replace the same
    # method at the same time would restore it in the wrong order, and one replacement would stay
    # for good. So an object is one worker's at a time, until its example is over.
    class Claims
      # Seconds between looks at whether the others still live.
      PATIENCE = 0.5

      def initialize
        @mutex = Support::Mutex.new
        @given_back = Thread::ConditionVariable.new
        @holders = {}.compare_by_identity
        @wanted = {}.compare_by_identity # by those who wait
      end

      def take(thing, worker)
        @mutex.synchronize do
          wait_for(thing, worker) unless free?(thing, worker)
          @holders[thing] = worker
        end
      end

      def give_back(worker)
        @mutex.synchronize { release(worker) }
      end

      # A thread that was ended in the middle of a test may not have restored anything.
      def clean_up_after_the_dead
        @mutex.synchronize { bury_the_dead } unless @holders.empty?
      end

      private

      def free?(thing, worker) = [nil, worker].include?(@holders[thing])

      # An example may have several threads that wait: one of them gets it for all.
      def wait_for(thing, worker)
        until free?(thing, worker)
          @wanted[worker] = thing
          raise ThreadError, <<~MESSAGE.tr("\n", ' ') if waits_for?(@holders[thing], worker)
            Tests that run at the same time replace methods of the same objects in a different order,
            so each waits for the other. This one gives up.
          MESSAGE

          @given_back.wait(@mutex, PATIENCE)
          bury_the_dead
        end
      ensure
        @wanted.delete(worker)
      end

      # Itself or by way of others, some of whom may just have closed a circle without this worker.
      def waits_for?(holder, worker)
        seen = []
        until holder.nil? || holder.equal?(worker) || seen.include?(holder)
          seen << holder
          holder = @holders[@wanted[holder]]
        end
        holder.equal?(worker)
      end

      def bury_the_dead
        @holders.values.uniq.reject(&:alive?).each do |worker|
          worker.restore_everything
          release(worker)
        end
      end

      def release(worker)
        @holders.delete_if { |_thing, holder| holder.equal?(worker) }
        @given_back.broadcast
      end
    end
    private_constant :Claims
  end
end
