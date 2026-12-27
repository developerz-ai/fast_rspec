# frozen_string_literal: true

require 'io/wait'
require_relative 'room'
require_relative 'termination'

module FastRspec
  module Runner
    # Parent side of the process pools. Starts as many workers as the work is worth and hands them
    # units. The unit of a worker that dies has failed like any other: Verdicts has it run once more, unless that is
    # switched off.
    class Supervisor
      # How often to look for workers that died without their socket closing (a process the test
      # left behind can hold it open).
      REAP_SECONDS = 0.5

      # How often to reconsider the number of workers while nothing has been heard of the first.
      HIRING_SECONDS = 0.01

      # Seconds of work a worker may hold on to beyond the unit it runs, so that it need not wait
      # for us after each. Little, since nobody else can take it; and only units known to be short.
      AHEAD = 0.005

      # So that units that take no time at all do not all go to one worker.
      SHORTEST = AHEAD / 50

      # Seconds for the workers' own hooks and exit handlers when the run ends before its time. CI
      # systems that cancel a job ask once and kill 5 to 10 s later.
      LAST_SECONDS = 3

      # There may be no room for as many workers as wanted.
      NO_ROOM = [Errno::EAGAIN, Errno::ENOMEM, Errno::EMFILE, Errno::ENFILE].freeze

      # For the units with these indexes. `start` is called with a worker id and returns [pid, wire].
      # `prepared` is the seconds that the pool took to get ready for the first worker. `alone` says that
      # nothing else runs in the meantime.
      def initialize(verdicts, staffing, indexes, prepared: nil, alone: false, &start)
        @prepared = prepared
        @alone = alone
        @verdicts = verdicts
        @driver = verdicts.driver
        @scheduler = scheduler = verdicts.scheduler
        @lookout = Lookout.new(@driver, scheduler)
        @staffing = staffing
        @limit = staffing.limit
        @start = start
        @queue = WorkQueue.new(scheduler, indexes, @limit, urgent: indexes.select { |index| scheduler.failed?(index) })
        @boot = 0.0
        @slots = {}
        @interrupts = @started = 0
        @next_reap = clock + REAP_SECONDS
      end

      # Until all units have run, or failures have to be confirmed first. Then call it again.
      def run
        previous = trap('INT') { interrupt }
        @staffing.in_any_case.times { |id| start_beside(id) if id < @limit } if @started.zero?
        hire
        listen until @slots.empty?
        raise Interrupt if @interrupts.positive?
      ensure
        Termination.held_back { dismiss(previous) }
      end

      private

      # Starts workers as long as what is left to do is worth another one: in the place of those, too,
      # that have come too far in the order of the units for what is left.
      def hire
        return if stopped? || !vacancies?

        start(free_id) if useful.zero? # somebody has to
        seconds = @queue.seconds(@staffing.pace(under_way))
        return if seconds < @boot * (useful + 1) # they are done before it is ready

        missing(seconds).times { start_beside(free_id) if vacancies? && !stopped? }
      end

      # With a large app each fork takes a while. Those that are ready need not wait for the last one.
      def start_beside(id)
        start(id)
        hear(0)
      end

      # Those that are still booting will each take a unit.
      def missing(seconds)
        booting = @slots.each_value.count { |slot| slot.state == :booting }
        [@staffing.wanted(seconds, @queue.tests) - @slots.size, @queue.size - booting].min.clamp(0..)
      end

      # How many workers can take whatever comes next.
      def useful = @slots.each_value.count { |slot| useful?(slot) }

      def useful?(slot) = slot.staying? && @queue.open_to?(slot.last)

      # For each worker the time since it began what it is doing, and the number of tests in that.
      def under_way
        now = clock
        @slots.each_value.map { |slot| [now - slot.since, tests(slot.backlog.first)] }
      end

      def tests(index) = index ? @scheduler.tests(index) : 0

      def vacancies? = @slots.size < @limit && !@queue.empty?

      def free_id
        taken = @slots.each_value.map(&:id)
        (0..).find { |id| !taken.include?(id) }
      end

      def start(id)
        Room.check
        pid, wire = @start.call(id)
        @started += 1
        @slots[wire.io] = WorkerSlot.new(id, pid, wire, [], clock, [], -1, :booting)
      rescue *NO_ROOM => e
        raise BootError, "worker #{id} could not be started: #{e.message}" if @slots.empty?

        @limit = @slots.size
        Runner.say "no room for more than #{@limit} #{@limit == 1 ? 'worker' : 'workers'}: #{e.message}"
      end

      def listen
        patience = vacancies? && @queue.guesswork? ? HIRING_SECONDS : REAP_SECONDS
        hear(patience)
        reap if clock >= @next_reap
        hire
      end

      # Takes in what the workers have to say, a message from each, or waits that long for one.
      def hear(patience)
        ready, = IO.select(@slots.keys, nil, nil, patience)
        ready&.each { |io| receive(@slots.fetch(io)) }
      end

      # A dead worker is buried once everything it managed to send has been read.
      def reap
        @next_reap = clock + REAP_SECONDS
        @slots.values.each do |slot| # rubocop:disable Style/HashEachMethods -- `bury` changes @slots
          bury(slot) if slot.ended? && !slot.wire.io.wait_readable(0)
          look_at(slot) if slot.backlog.any?
        end
        mention_stragglers if @interrupts.positive? && !@waiting
      end

      def clock = Clock.now

      def receive(slot)
        type, *body = slot.wire.read_message { slot.ended? }
        case type
        when :ready then welcome(slot, *body)
        when :unfit then excuse(slot, *body)
        when :trace then @lookout.trace(slot.backlog.first, slot.place, *body)
        when :done then complete(slot, *body)
        when :lost then lose(slot, *body)
        when :bye
          slot.state = :gone # soon: nobody has to wait for its exit handlers but the end of the run
          @driver.finished(*body, slot) unless slot.excused # its hooks had nothing to clean up
        when :left then slot.left = true
        when :fatal then raise BootError, "worker #{slot.id} failed to start: #{body.first}"
        else bury(slot)
        end
      end

      # `seconds` is what the worker took to boot, without waiting for a CPU. Counting that in, one run on a busy
      # machine would have many later ones believe that workers do not pay.
      def welcome(slot, answers, seconds)
        slot.answers = answers
        @verdicts.set_up
        @scheduler.record_setup(@prepared + seconds) if @prepared
        @prepared = nil # the others need not wait for that
        @boot = seconds
        dispatch(slot)
      end

      # The others do its share, and no more are started: where it has failed once, it will again.
      def excuse(slot, reason, payload)
        slot.state = :leaving
        @limit = @slots.each_value.count(&:staying?)
        slot.excused = @limit.positive? || @queue.empty?
        return @verdicts.excuse(slot.id, reason) if slot.excused

        @verdicts.unfit(payload, reason, @queue.size)
      end

      def dispatch(slot)
        indexes = stopped? || slot.status ? [] : take(slot)
        slot.since = clock
        slot.said = 0
        slot.backlog.concat(indexes)
        slot.state = slot.backlog.empty? ? :leaving : :working
        indexes << Wire::STOP if slot.state == :leaving
        slot.wire.send_indexes(indexes) if indexes.any?
      rescue Wire::Closed
        nil # it died after its last answer; the closed socket is the next thing we read
      end

      # At least one unit for a worker that has none, if there is any that it may run.
      def take(slot)
        ahead = slot.backlog.sum { |index| cost(index) }
        indexes = []
        return indexes if ahead > AHEAD / 2

        while (index = next_for(slot)) && (ahead.zero? || ahead + cost(index) <= AHEAD)
          ahead += cost(index)
          @queue.take(index)
          indexes << slot.last = index
        end
        indexes
      end

      def next_for(slot)
        @queue.next_after(slot.last) { @slots.each_value.any? { |other| !other.equal?(slot) && useful?(other) } }
      end

      def cost(index) = [@scheduler.seconds(index) || AHEAD, SHORTEST].max

      def complete(slot, payload, seconds, notes)
        index = finish(slot)
        @staffing.learn(seconds, tests(index)) unless @scheduler.seconds(index)
        final = @alone ? slot.history.one? : serial_so_far?(slot, index)
        answer = Verdicts::Answer.new(index, slot, payload, nil, seconds, notes)
        # Unless this may end the run, the worker need not wait until it has been reported.
        reported_first = !@queue.empty? && (answer.failed? || answer.cut_short? || @driver.fail_fast?)
        dispatch(slot) unless reported_first
        @verdicts.take(answer, final: final)
        dispatch(slot) if reported_first
      end

      # Whether the unit has just run as in a serial run: in the only worker there has been, after all
      # the units before it.
      def serial_so_far?(slot, index) = @started == 1 && slot.history.size == index + 1

      # Without a unit it was the farewell that got lost; the worker's exit is reported next.
      def lose(slot, reason)
        return if slot.backlog.empty?

        report_loss(slot, reason)
        dispatch(slot)
      end

      def finish(slot)
        index = slot.backlog.shift
        slot.history << @driver.units[index]
        index
      end

      def report_loss(slot, reason)
        index = finish(slot)
        @verdicts.take(Verdicts::Answer.lost(index, slot, reason, clock - slot.since))
      end

      def stopped? = @verdicts.ended? || @verdicts.paused? || @interrupts.positive?

      # Nobody is left unless the run ends before its time: a SIGTERM, say, or a formatter that raised.
      # Servers that `before(:suite)` has started are not to outlive it. With the handler from before an interrupt may
      # raise: in here, so that whoever is left is killed all the same.
      def dismiss(handler)
        trap('INT', handler || 'DEFAULT')
        return if @slots.empty?

        tell(Wire::LEAVE)
        deadline = clock + LAST_SECONDS
        Clock.sleep(0.01) until @slots.each_value.all?(&:ended?) || clock > deadline
      ensure
        Termination.at_once { signal('KILL') }
        lost = @slots.each_value.reject { |slot| dismissed?(slot) }
        lost.each { |slot| Hooks.run(:worker_lost, slot.id) }
      end

      # In good order, that is. Either way nothing of it is left here.
      def dismissed?(slot)
        slot.reap.success? && slot.got_through?
      ensure
        slot.wire.close
      end

      # The signal has them look at what is on the wire.
      def tell(word)
        @slots.each_value do |slot|
          slot.wire.send_word(word)
        rescue Wire::Closed
          next # already gone
        end
        signal('INT')
      end

      # Waits before forgetting the slot: a worker stuck on its way out can still be interrupted.
      def retire(slot)
        slot.reap
        @slots.delete(slot.wire.io)
        slot.wire.close
      end

      # What it was given but had not begun is as good as new.
      def bury(slot)
        retire(slot)
        return check_exit(slot) if slot.state == :gone

        Hooks.run(:worker_lost, slot.id)
        reason = "worker #{slot.id} died (#{slot.status})#{Aftermath.cause(slot.status)}"
        return if @interrupts > 1
        raise BootError, "#{reason} while starting" if slot.state == :booting

        @queue.put_back(slot.backlog.drop(1))
        report_death(slot, reason)
        start(slot.id) if vacancies? && !stopped?
      end

      # All its tests have been reported. What then runs are handlers they have registered.
      def check_exit(slot)
        Hooks.run(:worker_lost, slot.id) unless slot.left
        return if @interrupts > 1 || slot.status.success? || (slot.status.exited? && !@driver.heeds_exit_status?)

        @driver.crashed(nil, "an exit handler has ended worker #{slot.id} (#{slot.status})", slot)
      end

      def report_death(slot, reason)
        return report_loss(slot, reason) if slot.backlog.any?

        @driver.crashed(nil, "#{reason} while shutting down", slot)
      end

      def look_at(slot)
        index = slot.backlog.first
        seconds = clock - slot.since
        return if seconds < @lookout.due(index, slot.said)

        slot.said += 1
        return @lookout.mention(index, seconds, slot.place) if slot.said == 1

        signal(Worker::WHERE, [slot]) if slot.answers
      end

      # The first Ctrl-C has the workers come to an end and reports; the second stops at once.
      # From a terminal it reaches them as well, but not if somebody else sent it.
      def interrupt
        @interrupts += 1
        return signal('KILL') if @interrupts > 1

        tell(Wire::INTERRUPT)
        @verdicts.interrupted
      end

      def mention_stragglers
        @waiting = true
        running = @slots.each_value.filter_map { |slot| slot.backlog.first }
        Runner.mention_waiting_for(running.map { |index| @driver.units[index] }, @driver)
      end

      # Safe inside the trap. The loop, or `run` on its way out, does the reaping.
      def signal(name, slots = @slots.each_value)
        slots.each do |slot|
          next if slot.status

          Process.kill(name, slot.pid)
        rescue Errno::ESRCH
          next # already gone
        end
      end
    end
  end
end
