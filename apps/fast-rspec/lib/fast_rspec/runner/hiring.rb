# frozen_string_literal: true

require_relative 'room'

module FastRspec
  module Runner
    # The Supervisor's part about how many workers there are, and which.
    module Hiring
      # There may be no room for as many workers as wanted.
      NO_ROOM = [Errno::EAGAIN, Errno::ENOMEM, Errno::EMFILE, Errno::ENFILE].freeze

      private

      def hire_in_any_case = start_several(@staffing.in_any_case) { fit < @limit }

      # Starts workers as long as what is left to do is worth another one: in the place of those, too,
      # that have come too far in the order of the units for what is left.
      def hire
        return if stopped? || !vacancies?

        start_or_make_room if useful.zero? # somebody has to
        seconds = @queue.seconds(@staffing.pace(under_way))
        return if seconds < @boot * (useful + 1) # they are done before it is ready

        start_several(missing(seconds)) { vacancies? && room? && !stopped? }
      end

      # With a large app each fork takes a while. Those that are ready need not wait for the last one, and some may
      # have said by then that they can run nothing.
      def start_several(count)
        count.times do |index|
          @coming = count - index - 1
          next unless yield

          start(free_id)
          hear(0)
        end
      end

      # Those that are still booting will each take a unit.
      def missing(seconds)
        booting = @slots.each_value.count { |slot| slot.state == :booting }
        wanted = @staffing.wanted(seconds, @queue.tests) + resting.size
        [[wanted, @limit].min - @slots.size, @queue.size - booting].min.clamp(0..)
      end

      # How many workers can take whatever comes next.
      def useful = @slots.each_value.count { |slot| useful?(slot) }

      def useful?(slot) = slot.staying? && @queue.open_to?(slot.last)

      # For each worker the time since it began what it is doing, and the number of tests in that.
      def under_way
        now = clock
        @slots.each_value.reject(&:resting?).map { |slot| [now - slot.since, tests(slot.backlog.first)] }
      end

      def vacancies? = fit < @limit && !@queue.empty?

      def fit = @slots.each_value.count { |slot| !slot.excused && !slot.resting? }

      # Where the suite could not be set up once it hardly can be later: a port is in use, a database not empty.
      def free_id
        taken = @slots.each_value.map(&:id)
        (0...@staffing.limit).find { |id| !taken.include?(id) && !@unfit.include?(id) } ||
          (0..).find { |id| !taken.include?(id) }
      end

      # There are as many ids as workers, since suites have a database or a port for each. Those that rest keep theirs.
      def room? = @slots.each_value.count { |slot| !slot.excused } < @limit

      # Only if nobody else can take what is left does one that rests have to go, though others may still run: the new
      # one gets its id.
      def start_or_make_room
        return start(free_id) if room? || resting.empty?

        send_home(resting.first) if @slots.each_value.none?(&:going?)
      end

      def start(id)
        Room.check
        pid, wire = @start.call(id)
        @started += 1
        @slots[wire.io] = WorkerSlot.new(id, pid, wire, [], clock, [], -1, :booting)
      rescue *NO_ROOM => e
        raise BootError, "worker #{id} could not be started: #{e.message}" if @slots.empty?

        @coming = 0
        @limit = @slots.size
        Runner.say "no room for more than #{@limit} #{@limit == 1 ? 'worker' : 'workers'}: #{e.message}"
      end

      # The others do its share, those that are about to be started as well. After them there will be no more: where it
      # has failed once, it will again.
      def excuse(slot, reason, payload)
        slot.state = :leaving
        @unfit << slot.id
        @limit = @slots.each_value.count { |other| !other.going? } + @coming
        @limit = 1 if stopped? && @limit.zero? # if there is more to run after a pause, somebody else has to try
        slot.excused = @limit.positive? || @queue.empty?
        return @verdicts.excuse(slot.id, reason) if slot.excused

        @verdicts.unfit(payload, reason, @queue.size)
      end
    end
  end
end
