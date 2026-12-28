# frozen_string_literal: true

module FastRspec
  module Runner
    # The Supervisor's part about when a worker that has nothing left to run is told to leave. What it then does may
    # delete what the others still use: see `cleans_up_last?` of the driver. So it rests until nobody runs a unit.
    module Farewell
      # Seconds that the first one has to clean up alone. The others then find that what they share is gone, where all
      # at the same moment would each see it there and try to delete it. No longer, as it may wait for them.
      HEAD_START = 1

      # Seconds that a worker may take to start beyond twice what the last one took, while all others rest.
      SLOW_START = 3

      private

      def resting = @slots.each_value.select(&:resting?)

      def rest(slot)
        slot.state = :resting
        send_home(slot) unless @driver.cleans_up_last?
      end

      def send_home(slot)
        slot.state = :leaving
        slot.since = clock
        slot.wire.send_indexes([Wire::STOP])
      rescue Wire::Closed
        nil # it is dead, which the closed socket tells us next
      end

      def send_all_home
        return if resting.empty? || !(all_done? || stuck?)

        (@cleaned_up ? resting : resting.first(1)).each { |slot| send_home(slot) }
        @cleaned_up = true
      end

      # One that still boots will get no unit, and may wait for what one that rests holds.
      def all_done?
        (@queue.empty? || stopped?) && @slots.each_value.none? do |slot|
          slot.state == :working || (slot.state == :leaving && clock - slot.since < HEAD_START)
        end
      end

      # What takes unusually long may wait, too: for a lock that a process keeps until it ends, say. A unit does by
      # what the Lookout says, and a worker that starts if nobody else does anything.
      def stuck?
        working, booting = @slots.each_value.select(&:staying?).partition { |slot| slot.state == :working }
        return working.any? { |slot| slot.said.positive? } if working.any?

        booting.any? { |slot| clock - slot.since > SLOW_START + (2 * @boot) }
      end
    end
  end
end
