# frozen_string_literal: true

require_relative 'thread_work'

module FastRspec
  module Runner
    # One run of the thread pool. The calling thread hands out units and receives every result, so
    # nothing starts after a stop. Each worker thread boots, runs and shuts down its own slot. A
    # unit that raises is reported and its worker carries on; one that ends its thread costs that
    # thread, which is replaced. So are those that a test ends which ends all threads it finds.
    class ThreadCrew
      # A thread gets its units from the inbox and puts its events in the outbox. `begun` says whether it has taken
      # up its `current` unit, and `stray` is a failure that may be that one's, see `suspect`.
      Slot = Struct.new(:id, :history, :inbox, :outbox, :current, :thread, :begun, :stray)

      # Each thread's last event is one of these.
      FAREWELLS = %i[left unbooted].freeze

      # How long a thread that was told to die gets for its `ensure` blocks.
      LAST_SECONDS = 2

      Failure = ThreadWork::Failure

      def initialize(size, verdicts)
        @size = size
        @verdicts = verdicts
        @driver = verdicts.driver
        @scheduler = verdicts.scheduler
        @news = Thread::Queue.new # slots with an event
        @slots = []
        @interrupts = @accidents = 0
        @caller = Thread.current
        @busy = false
        @raising = Thread::Queue.new
        # What a thread that a test has started may raise in this one. The assertions of RSpec and Minitest are no
        # StandardErrors.
        @strays = [StandardError, SystemExit, *@driver.assertions]
        @watchman = Watchman.new(@driver, @scheduler)
        @work = ThreadWork.new(@driver, @watchman, @news) { aborted? }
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
      rescue SystemExit # raised here by a thread that a test has started; it would end the run without a word
        @verdicts.release
        raise Error, 'a thread called `exit` while results were being reported'
      ensure
        @watchman.stop
        trap('INT', previous || 'DEFAULT')
      end

      private

      # The first Ctrl-C lets the units in flight finish and be reported; the second does not wait.
      # Not every Ruby delivers an exception raised for another thread at once, or before the run
      # is over. So the calling thread is woken by its queue, unless it is busy elsewhere.
      def interrupt
        @interrupts += 1
        return announce_interrupt if @interrupts == 1
        return unless @interrupts == 2

        raising = @busy
        @news << nil unless raising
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
        Clock.sleep(LAST_SECONDS) if @raising.pop
        raise Interrupt
      end

      def aborted? = @interrupts > 1

      def ended? = @verdicts.ended? || @interrupts.positive?

      def stopped? = ended? || @verdicts.paused?

      def run_shared(indexes)
        @queue = WorkQueue.new(@scheduler, indexes, @size, urgent: indexes.select { |index| @scheduler.failed?(index) })
        until @queue.empty? || ended?
          run_threads
          busy { confirm } if @verdicts.paused?
        end
      end

      # After an interrupt there is no second run; `run` releases what is held.
      def confirm
        @verdicts.run_again { |index| run_alone([index]) } unless @interrupts.positive?
      end

      def run_threads
        undisturbed do
          [@size, @queue.size].min.times { |id| start(id) }
          until @slots.empty?
            slot, stray = next_event
            busy { stray ? suspect(stray) : receive(slot) }
          end
        end
      rescue SignalException # SIGTERM, say, or the second Ctrl-C: tests that run may take too long
        put_down
        raise
      ensure
        dismiss
      end

      # Returns a slot whose thread has something to say, or else nil and an exception that is for a test. After an
      # interrupt neither, which `busy` knows about.
      def next_event
        until (slot = next_slot)
          return if aborted?

          # Where threads can shut each other out for ever, silence may mean that they have.
          Deadlocks.break_up(@slots.filter_map(&:thread)) if Deadlocks.expected?
        end
        slot
      rescue SignalException
        raise
      rescue Exception => e # rubocop:disable Lint/RescueException -- see `suspect`
        raise if e.backtrace.to_a.any? { |line| line.start_with?(__FILE__) } # somebody means this thread

        @slots.each { |one| @news << one unless one.outbox.empty? } # one may have been lost on its way here
        [nil, Failure.new(e)]
      end

      # Nil after a while of silence.
      def next_slot
        slot = open_to_strays { @news.pop(timeout: Deadlocks::PATIENCE) } || vanished
        slot unless slot&.outbox&.empty?
      end

      # A stray exception must not cut off the report of a result, so it waits until this thread is `open_to_strays`.
      # Not so that of a Timeout, which a formatter may use. TruffleRuby would have an Interrupt wait as well, whatever
      # the class.
      def undisturbed
        return yield if RUBY_ENGINE == 'truffleruby'

        require 'timeout'
        done = false
        Thread.handle_interrupt({ ::Timeout::Error => :immediate }.merge(@strays.to_h { |stray| [stray, :never] })) do
          yield
          done = true
        end
      rescue *@strays => e
        raise unless done

        busy { suspect(Failure.new(e)) }
      end

      def open_to_strays(&)
        return yield if RUBY_ENGINE == 'truffleruby'

        Thread.handle_interrupt(@strays.to_h { |stray| [stray, :immediate] }, &)
      end

      # The slot of a thread that was ended before it could say anything, or when it was about to.
      def vanished
        slot = @slots.find { |one| one.thread&.alive? == false }
        slot.outbox << [:left, nil, Failure.new] if slot&.outbox&.empty?
        slot
      end

      # Whoever is still here when the run ends early: let them finish, unless told twice to stop.
      def dismiss
        @slots.each { |slot| slot.inbox << nil } unless aborted?
        until @slots.empty? || aborted?
          slot, = next_event
          part_with(slot) if slot && FAREWELLS.include?(slot.outbox.pop.first)
        end
        return if @slots.empty?

        put_down
        raise Interrupt
      end

      # Nothing of it is left then, for the units that are to run alone.
      def part_with(slot) = @slots.delete(slot).thread.join

      # A thread that has not come to life yet finds its inbox closed.
      def put_down
        @slots.each { |slot| slot.inbox.close }
        threads = @slots.filter_map(&:thread).each(&:kill)
        deadline = Clock.now + LAST_SECONDS
        threads.each { |thread| thread.join([deadline - Clock.now, 0].max) }
        @slots.clear
      end

      def start(id)
        slot = Slot.new(id, [], Thread::Queue.new, Thread::Queue.new)
        @slots << slot # first, so that an interrupt from here on finds it
        slot.thread = Thread.new do
          slot.thread = Thread.current # it may have something to say before `new` has returned
          open_to_strays { @work.run(slot) } # it inherits what `undisturbed` has set
        rescue Exception # rubocop:disable Lint/RescueException
          # Failures travel as events. What is left is an `ensure` that raised while the thread was
          # being killed, which must not reach `join` and take the interrupt's place.
        end
        slot
      end

      def receive(slot)
        event, body, *rest = slot.outbox.pop
        part_with(slot) if FAREWELLS.include?(event)
        case event
        when :ready then dispatch(slot)
        when :ran then complete(slot, body, *rest)
        when :unbooted then boot_again(slot, body)
        when :left then bury(slot, body, *rest)
        end
      end

      # Ruby raises in the main thread what a thread with `abort_on_exception` lets out, or one that calls `exit`.
      # Upstream runs the tests there. Which of those that run now it is for cannot be told, so each has to run again,
      # alone and in this thread.
      def suspect(failure)
        stray = "#{failure} (raised by a thread, maybe another test's)"
        running = @slots.select(&:current)
        running.each { |slot| slot.stray ||= stray }
        @driver.crashed(nil, stray, @slots.first || Slot.new(0, [])) if running.empty?
      end

      # It is not to blame if it was ended by a test that ends all other threads, or had to get out of a deadlock.
      # Then the next one will do, unless that goes on.
      def boot_again(slot, failure)
        accident = failure.error.nil? || failure.error.is_a?(ThreadError)
        @accidents += 1 if accident
        raise BootError, "worker #{slot.id} failed to start: #{failure}" if !accident || @accidents > @size

        replace(slot)
      end

      def replace(slot) = (start(slot.id) unless stopped? || @queue.empty?)

      # Threads see what any of them has done to the process. So it is the order in which units
      # start that matters, not the order in one thread: each may have whatever comes next, and
      # nothing is brought forward in a suite that has always run in one order.
      def dispatch(slot)
        slot.begun = false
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

      # `death` says why the thread has ended, if nobody told it to.
      def bury(slot, outcome, death)
        recover(slot, death) if death && slot.current
        retire(slot, outcome)
        replace(slot) if death
      end

      # Whoever is ended while waiting has not touched the unit that comes next. An exception, which another thread
      # has raised there, would have hit that unit in a serial run.
      def recover(slot, death)
        return @queue.put_back([slot.current]) unless slot.begun || death.error

        lose(slot, "worker #{slot.id} died (#{death})")
      end

      def report(slot, outcome, seconds, notes)
        reason = outcome.is_a?(Failure) ? outcome.to_s : slot.stray
        slot.stray = nil
        return lose(slot, reason, seconds) if reason

        slot.history << @driver.units[slot.current]
        # An exclusive unit that is the first in its slot has run as it would to be confirmed.
        final = slot.thread.nil? && slot.history.one?
        @verdicts.take(Verdicts::Answer.new(slot.current, slot, outcome, nil, seconds, notes), final: final)
      end

      def lose(slot, reason, seconds = 0.0)
        slot.history << @driver.units[slot.current]
        @verdicts.take(Verdicts::Answer.lost(slot.current, slot, reason, seconds))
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
        problem = as_worker(slot) { @work.boot(slot) }
        raise BootError, "worker 0 failed to start: #{problem}" if problem.is_a?(Failure)

        begin
          run_here(slot, indexes.shift) until indexes.empty? || stopped?
        ensure
          retire(slot, as_worker(slot) { @work.shutdown(slot) }) unless aborted?
        end
      end

      def run_here(slot, index)
        slot.current = index
        report(slot, *as_worker(slot) { @work.measure(slot, index) })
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
