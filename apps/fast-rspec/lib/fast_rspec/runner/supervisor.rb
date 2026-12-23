# frozen_string_literal: true

require 'io/wait'

module FastRspec
  module Runner
    # Parent side of the process pools. Starts as many workers as the work is worth and hands them
    # units. The unit of a worker that dies runs once more: with all others that failed, as Verdicts
    # has it, or at once if that is switched off.
    class Supervisor
      # `backlog` is what the worker has been given and not answered yet, the unit it runs first.
      # `since` is when that one began, or the worker was started, and `said` the number of messages about
      # that. `last` is the last unit it was given, and `left` says that its exit handlers have all run.
      Slot = Struct.new(:id, :pid, :wire, :backlog, :since, :history, :last, :state, :status, :said, :answers, :left) do
        def staying? = state != :leaving && state != :gone
      end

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
      # `begun` is when the pool began to prepare for the first worker. `alone` says that nothing else
      # runs in the meantime.
      def initialize(verdicts, staffing, indexes, begun: nil, alone: false, &start)
        @begun = begun
        @alone = alone
        @verdicts = verdicts
        @driver = verdicts.driver
        @scheduler = scheduler = verdicts.scheduler
        @lookout = Lookout.new(@driver, scheduler)
        @staffing = staffing
        @limit = staffing.limit
        @start = start
        urgent = indexes.select { |index| scheduler.failed?(index) }
        @queue = WorkQueue.new(scheduler, indexes, staffing.limit, urgent: urgent)
        @boot = 0.0
        @retried = {}
        @slots = {}
        @interrupts = @started = 0
        @next_reap = clock + REAP_SECONDS
      end

      # Until all units have run, or failures have to be confirmed first. Then call it again.
      def run
        previous = trap('INT') { interrupt }
        hire
        listen until @slots.empty?
        raise Interrupt if @interrupts.positive?
      ensure
        trap('INT', previous || 'DEFAULT')
        dismiss
      end

      private

      # Starts workers as long as what is left to do is worth another one: in the place of those, too,
      # that have come too far in the order of the units for what is left.
      def hire
        return if stopped? || !vacancies?

        start(free_id) if useful.zero? # somebody has to
        seconds = @queue.seconds(@staffing.pace(under_way))
        return if seconds < @boot * (useful + 1) # they are done before it is ready

        missing(seconds).times { start(free_id) if vacancies? }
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
        pid, wire = @start.call(id)
        @started += 1
        @slots[wire.io] = Slot.new(id, pid, wire, [], clock, [], -1, :booting)
      rescue *NO_ROOM => e
        raise BootError, "worker #{id} could not be started: #{e.message}" if @slots.empty?

        @limit = @slots.size
        Runner.say "no room for more than #{@limit} workers: #{e.message}"
      end

      def listen
        patience = vacancies? && @queue.guesswork? ? HIRING_SECONDS : REAP_SECONDS
        ready, = IO.select(@slots.keys, nil, nil, patience)
        ready&.each { |io| receive(@slots.fetch(io)) }
        reap if clock >= @next_reap
        hire
      end

      # A dead worker is buried once everything it managed to send has been read.
      def reap
        @next_reap = clock + REAP_SECONDS
        @slots.values.each do |slot| # rubocop:disable Style/HashEachMethods -- `bury` changes @slots
          bury(slot) if ended?(slot) && !slot.wire.io.wait_readable(0)
          look_at(slot) if slot.backlog.any?
        end
        mention_stragglers if @interrupts.positive? && !@waiting
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      def receive(slot)
        type, *body = slot.wire.read_message
        case type
        when :ready then welcome(slot, *body)
        when :trace then @lookout.trace(slot.backlog.first, place(slot), *body)
        when :done then complete(slot, *body)
        when :lost then lose(slot, *body)
        when :bye
          slot.state = :gone # soon: nobody has to wait for its exit handlers but the end of the run
          @driver.finished(*body, slot)
        when :left then slot.left = true
        when :fatal then raise BootError, "worker #{slot.id} failed to start: #{body.first}"
        else bury(slot)
        end
      end

      def welcome(slot, answers)
        slot.answers = answers
        @scheduler.record_setup(clock - @begun) if @begun
        @begun = nil # the others need not wait for that
        @boot = clock - slot.since
        dispatch(slot)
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
        @verdicts.take(Verdicts::Answer.new(index, slot, payload, nil, seconds, notes), final: final)
        dispatch(slot)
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
      # Servers that `before(:suite)` has started are not to outlive it.
      def dismiss
        return if @slots.empty?

        tell(Wire::LEAVE)
        deadline = clock + LAST_SECONDS
        sleep 0.01 until @slots.each_value.all? { |slot| ended?(slot) } || clock > deadline
      ensure
        signal('KILL')
        lost = @slots.each_value.reject { |slot| dismissed?(slot) }
        lost.each { |slot| Hooks.run(:worker_lost, slot.id) }
      end

      # In good order, that is. Either way nothing of it is left here.
      def dismissed?(slot)
        slot.status ||= Process.wait2(slot.pid).last
        slot.status.success? && left?(slot)
      ensure
        slot.wire.close
      end

      # From what is still to be read. A handler of a test may have cut off the others, by `exit!` say.
      def left?(slot)
        while !slot.left && slot.wire.io.wait_readable(0) && (type, = slot.wire.read_message)
          slot.left = type == :left
        end
        slot.left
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

      def ended?(slot) = slot.status ||= Process.wait2(slot.pid, Process::WNOHANG)&.last

      # Waits before forgetting the slot: a worker stuck on its way out can still be interrupted.
      def retire(slot)
        slot.status ||= Process.wait2(slot.pid).last
        @slots.delete(slot.wire.io)
        slot.wire.close
      end

      # What it was given but had not begun is as good as new.
      def bury(slot)
        retire(slot)
        return check_exit(slot) if slot.state == :gone

        Hooks.run(:worker_lost, slot.id)
        reason = "worker #{slot.id} died (#{slot.status})#{explain(slot.status)}"
        return if @interrupts > 1
        raise BootError, "#{reason} while starting" if slot.state == :booting

        @queue.put_back(slot.backlog.drop(1))
        retry_unit(slot.backlog.first) || report_death(slot, reason)
        start(slot.id) unless stopped? || @queue.empty?
      end

      # All its tests have been reported. What then runs are handlers they have registered.
      def check_exit(slot)
        Hooks.run(:worker_lost, slot.id) unless slot.left
        return if @interrupts > 1 || slot.status.success? || (slot.status.exited? && !@driver.heeds_exit_status?)

        @driver.crashed(nil, "an exit handler has ended worker #{slot.id} (#{slot.status})", slot)
      end

      def explain(status)
        return ', perhaps killed by the system for want of memory' if status.termsig == Signal.list['KILL']

        ', as a test closed its connection to the parent process' if status.exitstatus == Worker::DISCONNECTED
      end

      def retry_unit(index)
        return if index.nil? || stopped? || @retried[index] || @verdicts.confirm?

        @retried[index] = true
        @queue.retry(index)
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
        return @lookout.mention(index, seconds, place(slot)) if slot.said == 1

        signal(Worker::WHERE, [slot]) if slot.answers
      end

      def place(slot) = "worker #{slot.id} (process #{slot.pid})"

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
