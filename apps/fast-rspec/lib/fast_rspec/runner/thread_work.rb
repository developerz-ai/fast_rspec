# frozen_string_literal: true

module FastRspec
  module Runner
    # What a worker of the thread pool does: in a thread of its own, or in the calling one for units that run alone.
    # What a driver raises comes back as a Failure.
    class ThreadWork
      Failure = Struct.new(:error) do
        def to_s = error ? "#{error.class}: #{error.message}" : 'its thread was ended'
      end

      # A slot with an event goes into `news`. The block tells whether the run was told to stop at once.
      def initialize(driver, watchman, news, &aborted)
        @driver = driver
        @watchman = watchman
        @news = news
        @aborted = aborted
        @caller = Thread.current
        @booting = Mutex.new
      end

      # Ends in one event, which is prepared before anything that could end the thread: nothing can
      # rescue a Thread.exit, in a unit or in the driver's own boot and shutdown.
      def run(slot)
        farewell = [:unbooted, Failure.new]
        Runner.enter_worker(slot.id, thread: true)
        problem = boot(slot)
        return farewell[1] = problem if problem.is_a?(Failure)

        farewell = [:left, Failure.new, Failure.new]
        begin
          tell(slot, [:ready])
          farewell[2] = attempt { serve(slot) } # nil if it was told to leave
        ensure
          farewell[1] = shutdown(slot) unless @aborted.call
        end
      ensure
        tell(slot, farewell)
      end

      # One at a time: booting connects databases and loads code.
      def boot(slot)
        attempt do
          @booting.synchronize do
            Hooks.run(:worker_boot, slot.id)
            @driver.boot(slot.id)
          end
        end
      end

      def measure(slot, index)
        notes = Notes.new
        started = Clock.now
        outcome = @watchman.during(index, slot.id) { attempt { @driver.call(@driver.units[index], notes) } }
        [outcome, Clock.now - started, notes]
      end

      def shutdown(slot)
        attempt do
          @driver.shutdown
        ensure
          Hooks.run(:worker_exit, slot.id)
        end
      end

      private

      def serve(slot)
        while (index = slot.inbox.pop)
          slot.begun = true
          tell(slot, [:ran, *measure(slot, index)])
        end
      end

      def tell(slot, event)
        slot.outbox << event
        @news << slot
      end

      # SystemExit included: `exit` in a test must not end the process under everyone else. But a SIGTERM
      # is to end it, even if it comes while the calling thread, the one to get it, runs a unit.
      def attempt
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException -- handed to the calling thread
        raise if @aborted.call || (e.instance_of?(SignalException) && Thread.current == @caller)

        Failure.new(e)
      end
    end
  end
end
