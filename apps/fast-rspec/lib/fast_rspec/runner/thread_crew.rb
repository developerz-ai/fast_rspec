# frozen_string_literal: true

module FastRspec
  module Runner
    # One run of the thread pool. The calling thread hands out units and receives every result, so
    # nothing starts after a stop. Each worker thread boots, runs and shuts down its own slot. A
    # unit that raises is reported and its worker carries on; one that ends its thread costs that
    # thread, which is replaced. Neither is retried: unlike a killed process, both are the unit's
    # own doing.
    class ThreadCrew
      Slot = Struct.new(:id, :history, :inbox, :current, :thread)

      # Each thread's last event is one of these.
      FAREWELLS = %i[left died unbooted].freeze

      # How long a thread that was told to die gets for its `ensure` blocks.
      LAST_SECONDS = 2

      Failure = Struct.new(:error) do
        def to_s = error ? "#{error.class}: #{error.message}" : 'its thread was ended'
      end

      def initialize(size, driver, scheduler)
        @size = size
        @driver = driver
        @scheduler = scheduler
        @events = Thread::Queue.new
        @booting = Mutex.new
        @slots = []
        @interrupts = 0
        @caller = Thread.current
        @busy = false
        @raising = Thread::Queue.new
        @stopped = false
      end

      def run(shared, exclusive)
        previous = trap('INT') { interrupt }
        run_shared(shared)
        busy { run_exclusive(exclusive) } unless exclusive.empty? || stopped?
        raise Interrupt if @interrupts.positive?
      ensure
        trap('INT', previous || 'DEFAULT')
      end

      private

      # The first Ctrl-C lets the units in flight finish and be reported; the second does not wait.
      # Not every Ruby delivers an exception raised for another thread at once, or before the run
      # is over. So the calling thread hears of it from its queue, unless it is busy elsewhere.
      def interrupt
        @interrupts += 1
        return unless @interrupts == 2

        raising = @busy
        @events << [:abort] unless raising
        @raising << raising
        @caller.raise(Interrupt) if raising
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

      def stopped? = @stopped || @interrupts.positive?

      def run_shared(queue)
        @queue = queue
        [@size, queue.size].min.times { |id| start(id) }
        until @slots.empty?
          event = @events.pop
          busy { receive(*event) }
        end
      ensure
        dismiss
      end

      # Whoever is still here when the run ends early: let them finish, unless told twice to stop.
      def dismiss
        @slots.each { |slot| slot.inbox << nil } unless aborted?
        until @slots.empty? || aborted?
          event, slot = @events.pop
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

      def receive(event, slot = nil, body = nil, seconds = nil)
        @slots.delete(slot) if FAREWELLS.include?(event)
        case event
        when :abort then raise Interrupt
        when :ready then dispatch(slot)
        when :ran then complete(slot, body, seconds)
        when :unbooted then raise BootError, "worker #{slot.id} failed to start: #{body}"
        when :left then retire(slot, body)
        when :died then bury(slot, body)
        end
      end

      def dispatch(slot)
        slot.current = stopped? ? nil : @queue.shift
        slot.history << @driver.units[slot.current] if slot.current
        slot.inbox << slot.current
      end

      def complete(slot, outcome, seconds)
        report(slot, outcome, seconds)
        dispatch(slot)
      end

      def retire(slot, outcome)
        return @driver.finished(outcome, slot) unless outcome.is_a?(Failure)

        @driver.crashed(nil, "worker #{slot.id} failed while shutting down (#{outcome})", slot)
      end

      def bury(slot, outcome)
        @driver.crashed(@driver.units[slot.current], "worker #{slot.id} died (#{Failure.new})", slot)
        retire(slot, outcome)
        start(slot.id) unless stopped? || @queue.empty?
      end

      def report(slot, outcome, seconds)
        unit = @driver.units[slot.current]
        return @driver.crashed(unit, outcome.to_s, slot) if outcome.is_a?(Failure)

        @scheduler.record(unit, seconds)
        @stopped = true if @driver.result(unit, outcome, slot) == :stop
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
          @events << [:ran, slot, *measure(index)]
        end
      end

      def measure(index)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        outcome = attempt { @driver.call(@driver.units[index]) }
        [outcome, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
      end

      # SystemExit included: `exit` in a test must not end the process under everyone else.
      def attempt
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException -- handed to the calling thread
        raise if aborted?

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
        slot = Slot.new(0, [])
        problem = as_worker(slot) { attempt { boot(slot) } }
        raise BootError, "worker 0 failed to start: #{problem}" if problem.is_a?(Failure)

        begin
          indexes.each { |index| run_here(slot, index) unless stopped? }
        ensure
          retire(slot, as_worker(slot) { attempt { shutdown(slot) } }) unless aborted?
        end
      end

      def run_here(slot, index)
        slot.current = index
        slot.history << @driver.units[index]
        report(slot, *as_worker(slot) { measure(index) })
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
