# frozen_string_literal: true

module FastRspec
  module Runner
    # One run of the thread pool. The calling thread hands out units and receives every result, so
    # nothing starts after a stop. Each worker thread boots, runs and shuts down its own slot. A
    # unit that raises is reported and its worker carries on; one that ends its thread costs that
    # thread, which is replaced.
    class ThreadCrew
      Slot = Struct.new(:id, :history, :inbox, :current, :thread)

      # Each thread's last event is one of these.
      FAREWELLS = %i[left died unbooted].freeze

      # How long a thread that was told to die gets for its `ensure` blocks.
      LAST_SECONDS = 2

      Failure = Struct.new(:error) do
        def to_s = error ? "#{error.class}: #{error.message}" : 'its thread was ended'
      end

      def initialize(size, verdicts)
        @size = size
        @verdicts = verdicts
        @driver = verdicts.driver
        @scheduler = verdicts.scheduler
        @events = Thread::Queue.new
        @booting = Mutex.new
        @slots = []
        @interrupts = 0
        @caller = Thread.current
        @busy = false
        @raising = Thread::Queue.new
        @watchman = Watchman.new(@driver, @scheduler)
      end

      def run(shared, exclusive)
        @surroundings = Surroundings.new
        previous = trap('INT') { interrupt }
        @watchman.start
        run_shared(shared)
        busy { run_exclusive(exclusive) }
        busy { confirm }
        raise Interrupt if @interrupts.positive?
      rescue SignalException, StandardError
        @verdicts.release
        raise
      ensure
        @watchman.stop
        trap('INT', previous || 'DEFAULT')
      end

      private

      # The first Ctrl-C lets the units in flight finish and be reported; the second does not wait.
      # Not every Ruby delivers an exception raised for another thread at once, or before the run
      # is over. So the calling thread hears of it from its queue, unless it is busy elsewhere.
      def interrupt
        @interrupts += 1
        return announce_interrupt if @interrupts == 1
        return unless @interrupts == 2

        raising = @busy
        @events << [:abort] unless raising
        @raising << raising
        @caller.raise(Interrupt) if raising
      end

      # Threads run their units to the end, unless the driver has a way to stop them.
      def announce_interrupt
        @verdicts.interrupted
        Runner.mention_waiting_for(@slots.filter_map(&:current).map { |index| @driver.units[index] }, @driver)
      end

      # For whatever the calling thread does beyond waiting for events: units, driver callbacks.
      def busy
        @busy = true
        collect_interrupt if aborted?
        yield
      rescue Interrupt
        collected = true
        raise
      ensure
        @busy = false
        collect_interrupt if aborted? && !collected
      end

      # If one is on its way to this thread, it must not arrive once the run is over.
      def collect_interrupt
        sleep(LAST_SECONDS) if @raising.pop
        raise Interrupt
      end

      def aborted? = @interrupts > 1

      def ended? = @verdicts.ended? || @interrupts.positive?

      def stopped? = ended? || @verdicts.paused?

      def run_shared(indexes)
        @queue = WorkQueue.new(@scheduler, indexes, @size, urgent: indexes.select { |index| @scheduler.failed?(index) })
        until @queue.empty? || ended?
          [@size, @queue.size].min.times { |id| start(id) }
          wait_for_threads
          busy { confirm } if @verdicts.paused?
        end
      end

      # After an interrupt there is no second run; `run` releases what is held.
      def confirm
        @verdicts.run_again { |index| run_alone([index]) } unless @interrupts.positive?
      end

      def wait_for_threads
        until @slots.empty?
          event = next_event
          busy { receive(*event) }
        end
      rescue SignalException # SIGTERM, say, or the second Ctrl-C: tests that run may take too long
        put_down
        raise
      ensure
        dismiss
      end

      # Where threads can shut each other out for ever, silence may mean that they have.
      def next_event
        return @events.pop unless Deadlocks.expected?

        until (event = @events.pop(timeout: Deadlocks::PATIENCE))
          Deadlocks.break_up(@slots.filter_map(&:thread))
        end
        event
      end

      # Whoever is still here when the run ends early: let them finish, unless told twice to stop.
      def dismiss
        @slots.each { |slot| slot.inbox << nil } unless aborted?
        until @slots.empty? || aborted?
          event, slot = next_event
          @slots.delete(slot).thread.join if FAREWELLS.include?(event)
        end
        return if @slots.empty?

        put_down
        raise Interrupt
      end

      # A thread that has not come to life yet finds its inbox closed.
      def put_down
        @slots.each { |slot| slot.inbox.close }
        threads = @slots.filter_map(&:thread).each(&:kill)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LAST_SECONDS
        threads.each { |thread| thread.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) }
        @slots.clear
      end

      def start(id)
        slot = Slot.new(id, [], Thread::Queue.new)
        @slots << slot # first, so that an interrupt from here on finds it
        Thread.new do
          slot.thread = Thread.current
          work(slot)
        rescue Exception # rubocop:disable Lint/RescueException
          # Failures travel as events. What is left is an `ensure` that raised while the thread was
          # being killed, which must not reach `join` and take the interrupt's place.
        end
      end

      def receive(event, slot = nil, body = nil, *measured)
        @slots.delete(slot) if FAREWELLS.include?(event)
        case event
        when :abort then raise Interrupt
        when :ready then dispatch(slot)
        when :ran then complete(slot, body, *measured)
        when :unbooted then raise BootError, "worker #{slot.id} failed to start: #{body}"
        when :left then retire(slot, body)
        when :died then bury(slot, body)
        end
      end

      # Threads see what any of them has done to the process. So it is the order in which units
      # start that matters, not the order in one thread: each may have whatever comes next, and
      # nothing is brought forward in a suite that has always run in one order.
      def dispatch(slot)
        slot.current = stopped? ? nil : @queue.next_after(-1) { @driver.random_order? }
        @queue.take(slot.current) if slot.current
        slot.inbox << slot.current
      end

      def complete(slot, ...)
        report(slot, ...)
        dispatch(slot)
      end

      def retire(slot, outcome)
        return @driver.finished(outcome, slot) unless outcome.is_a?(Failure)

        @driver.crashed(nil, "worker #{slot.id} failed while shutting down (#{outcome})", slot)
      end

      def bury(slot, outcome)
        lose(slot, "worker #{slot.id} died (#{Failure.new})")
        retire(slot, outcome)
        start(slot.id) unless stopped? || @queue.empty?
      end

      def report(slot, outcome, seconds, notes)
        return lose(slot, outcome.to_s, seconds) if outcome.is_a?(Failure)

        slot.history << @driver.units[slot.current]
        # An exclusive unit that is the first in its slot has run as it would to be confirmed.
        final = slot.thread.nil? && slot.history.one?
        @verdicts.take(Verdicts::Answer.new(slot.current, slot, outcome, nil, seconds, notes), final: final)
      end

      def lose(slot, reason, seconds = 0.0)
        slot.history << @driver.units[slot.current]
        @verdicts.take(Verdicts::Answer.lost(slot.current, slot, reason, seconds))
      end

      # Always ends in one event, which is prepared before anything that could end the thread:
      # nothing can rescue a Thread.exit, in a unit or in the driver's own boot and shutdown.
      def work(slot)
        farewell = [:unbooted, slot, Failure.new]
        Runner.enter_worker(slot.id, thread: true)
        problem = attempt { boot(slot) }
        return farewell[2] = problem if problem.is_a?(Failure)

        farewell = [:died, slot, Failure.new]
        begin
          @events << [:ready, slot]
          serve(slot)
          farewell[0] = :left
        ensure
          farewell[2] = attempt { shutdown(slot) } unless aborted?
        end
      ensure
        @events << farewell
      end

      def serve(slot)
        while (index = slot.inbox.pop)
          @events << [:ran, slot, *measure(slot, index)]
        end
      end

      def measure(slot, index)
        notes = Notes.new
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        outcome = @watchman.during(index, slot.id) { attempt { @driver.call(@driver.units[index], notes) } }
        [outcome, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, notes]
      end

      # SystemExit included: `exit` in a test must not end the process under everyone else. But a SIGTERM
      # is to end it, even if it comes while the calling thread, the one to get it, runs a unit.
      def attempt
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException -- handed to the calling thread
        raise if aborted? || (e.instance_of?(SignalException) && Thread.current == @caller)

        Failure.new(e)
      end

      # One at a time: booting connects databases and loads code.
      def boot(slot)
        @booting.synchronize do
          Hooks.run(:worker_boot, slot.id)
          @driver.boot(slot.id)
        end
      end

      def shutdown(slot)
        @driver.shutdown
      ensure
        Hooks.run(:worker_exit, slot.id)
      end

      def run_exclusive(indexes)
        waiting = indexes.dup
        until waiting.empty? || ended?
          run_alone(waiting)
          confirm if @verdicts.paused?
        end
      end

      # In a slot of their own, on the calling thread. Takes them off the list.
      def run_alone(indexes)
        @surroundings.restore # before the slot boots, which may well set variables
        slot = Slot.new(0, [])
        problem = as_worker(slot) { attempt { boot(slot) } }
        raise BootError, "worker 0 failed to start: #{problem}" if problem.is_a?(Failure)

        begin
          run_here(slot, indexes.shift) until indexes.empty? || stopped?
        ensure
          retire(slot, as_worker(slot) { attempt { shutdown(slot) } }) unless aborted?
        end
      end

      def run_here(slot, index)
        slot.current = index
        report(slot, *as_worker(slot) { measure(slot, index) })
      end

      # The calling thread is a worker only while it does a worker's job, not in driver callbacks.
      # Nothing else runs then, so the whole process is: a server thread the unit starts belongs
      # to this worker too.
      def as_worker(slot)
        outer = Runner.worker_id # a run inside a test of another run
        Runner.enter_worker(slot.id)
        yield
      ensure
        Runner.enter_worker(outer)
      end
    end
  end
end
