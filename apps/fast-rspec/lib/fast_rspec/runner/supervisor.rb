# frozen_string_literal: true

require 'io/wait'
require_relative 'hiring'
require_relative 'termination'

module FastRspec
  module Runner
    # Parent side of the process pools. Starts as many workers as the work is worth and hands them
    # units. The unit of a worker that dies has failed like any other: Verdicts has it run once more, unless that is
    # switched off.
    class Supervisor
      include Hiring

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

      # Early exit of the active crew. Parked workers are handled by the invocation's teardown.
      module Dismissal
        private

        # Nobody is left unless the run ends before its time: a SIGTERM, say, or a formatter that raised.
        # Servers started by suite hooks must not outlive the run.
        def dismiss(handler)
          return quiesce(handler) if @teardown

          trap('INT', handler || 'DEFAULT')
          return if @slots.empty?

          tell(Wire::LEAVE)
          deadline = clock + LAST_SECONDS
          Clock.sleep(0.01) until @slots.each_value.all?(&:ended?) || clock > deadline
        ensure
          dismiss_ordinary unless @teardown
        end

        def dismiss_ordinary
          Termination.at_once { signal('KILL') }
          lost = @slots.each_value.reject { |slot| dismissed?(slot) }
          lost.each { |slot| Hooks.run(:worker_lost, slot.id) }
        end

        # Cut off units before any parked process can reconnect or tear down shared resources.
        # Do not replay example results here: a formatter may be the reason for unwinding.
        def quiesce(handler)
          return if @slots.empty?

          trap('INT') { escape }
          @teardown.abort!
          tell(Wire::LEAVE)
          quiesce_workers until @slots.empty? || @teardown.expired?
        ensure
          Termination.at_once { signal('KILL') }
          @slots.each_value do |slot|
            slot.reap
            slot.wire.close
            lost_worker(slot)
          end
          @slots.clear
          trap('INT', handler || 'DEFAULT')
        end

        def quiesce_workers
          ready, = IO.select(@slots.keys, nil, nil, HIRING_SECONDS)
          ready&.each do |io|
            slot = @slots.fetch(io)
            type, = read_worker_message(slot)
            case type
            when :parked then park(slot)
            when :left then slot.left = true
            end
          end
          ended = @slots.each_value.select { |slot| slot.ended? && !slot.wire.io.wait_readable(0) }
          ended.each do |slot|
            retire(slot)
            lost_worker(slot) unless slot.left
          end
        end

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
      end

      private_constant :Dismissal
      include Dismissal

      # One invocation's parked processes, across all of its supervisors. Only one may run
      # teardown at a time, including the exit handlers that run after its farewell.
      class Teardown
        def initialize(verdicts, limit:)
          @verdicts = verdicts
          @driver = verdicts.driver
          @parked = {}
          @live = {}
          @ids = {}
          @next_number = 0
          @lost = []
          @limit = limit
        end

        # Parking hands back the database slot, not resources that a suite hook keyed by
        # TEST_ENV_NUMBER may still hold. Keep those numbers reserved across all supervisors.
        def start(id)
          if @live.size >= @limit
            raise BootError, "deferred suite teardown holds #{@limit} workers; run with FAST_RSPEC_WORKERS=1"
          end

          number = [id, @next_number].max
          worker = yield id, number
          @live[worker.first] = true
          @next_number = number + 1
          worker
        end

        def park(slot)
          track(slot)
          @parked[slot.pid] = slot
          release(slot) if @deadline
        end

        def lost(slot)
          track(slot)
          @live.delete(slot.pid)
          @lost << slot.id
        end

        def abort!
          return if @deadline

          @deadline = clock + LAST_SECONDS
          @parked.each_value { |slot| release(slot) }
        end

        def expired? = @deadline && clock >= @deadline

        def interrupted! = @interrupted = true

        def cancel!
          @deadline = clock
          @parked.each_value { |slot| kill(slot) }
        end

        def finish
          trap('INT') { interrupt }
          drain
          raise Interrupt if @interrupted
        ensure
          Termination.held_back { discard_workers }
        end

        private

        def drain
          release_one until expired? || @parked.empty?
        rescue SignalException
          Termination.held_back do
            abort!
            release_one until expired? || @parked.empty?
          end
          raise
        end

        def track(slot) = @ids[slot.id] = true
        def clock = Clock.now

        def tell(slot, word)
          slot.wire.send_word(word)
        rescue Wire::Closed
          nil
        end

        def kill(slot)
          Process.kill('KILL', slot.pid) unless slot.status
        rescue Errno::ESRCH
          nil
        end

        def interrupt
          return cancel! if @interrupted || @deadline

          @verdicts.interrupted
          @interrupted = true
        end

        def release_one
          slot = @parked.each_value.first
          release(slot)
          await_exit(slot)
          return if expired?

          slot.wire.close
          @parked.delete(slot.pid)
          @live.delete(slot.pid)
          report_exit(slot)
        end

        def release(slot)
          tell(slot, Wire::LEAVE) if @deadline
          return unless slot.state == :parked

          tell(slot, Wire::SHUTDOWN)
          slot.state = :teardown
        end

        def await_exit(slot)
          until expired?
            io = slot.wire.io
            return if slot.ended? && (slot.left || !io.wait_readable(0))

            if slot.left
              Clock.sleep(0.01) # still wait for exit!, not just the last frame
            elsif io.wait_readable(REAP_SECONDS) && !hear(slot)
              return if slot.ended?

              Clock.sleep(0.01)
            end
          end
        end

        def hear(slot)
          type, payload = slot.wire.read_message(bounded: true) { expired? || slot.ended? }
          case type
          when :bye
            slot.state = :gone
            @driver.finished(payload, slot) unless slot.excused
          when :left then slot.left = true
          end
          type
        end

        def report_exit(slot)
          lost(slot) unless slot.left
          return if slot.state == :gone && slot.left && slot.status.success?
          return if slot.state == :gone && slot.status.exitstatus && !@driver.heeds_exit_status?

          @driver.crashed(nil, "worker #{slot.id} died (#{slot.status}) while shutting down", slot)
        end

        def discard_workers
          Termination.at_once { @parked.each_value { |slot| kill(slot) } }
          @parked.each_value do |slot|
            slot.reap
            slot.wire.close
            lost(slot)
          end
          @parked.clear
          @lost.each { |id| Hooks.run(:worker_lost, id) }
        ensure
          @ids.each_key { |id| Hooks.run(:worker_slot_release, id) }
        end
      end

      # `start` receives a worker id (and, for coordinated forks, a distinct environment-number index)
      # and returns [pid, wire].
      # `prepared` is the seconds that the pool took to get ready for the first worker. `alone` says that
      # nothing else runs in the meantime.
      def initialize(verdicts, staffing, indexes, prepared: nil, alone: false, teardown: nil, &start)
        @prepared = prepared
        @alone = alone
        @teardown = teardown
        @verdicts = verdicts
        @driver = verdicts.driver
        @scheduler = scheduler = verdicts.scheduler
        @lookout = Lookout.new(@driver, scheduler)
        @staffing = staffing
        @limit = staffing.limit
        @start = teardown ? ->(id) { teardown.start(id, &start) } : start
        @queue = WorkQueue.new(scheduler, indexes, @limit, urgent: indexes.select { |index| scheduler.failed?(index) })
        @boot = 0.0
        @slots = {}
        @interrupts = @started = @coming = 0
        @next_reap = clock + REAP_SECONDS
      end

      # Until all units have run, or failures have to be confirmed first. Then call it again.
      def run
        previous = trap('INT') { interrupt }
        hire_in_any_case if @started.zero?
        hire
        listen until resting? || @teardown&.expired?
        raise Interrupt if @interrupts.positive?

        completed = true
      ensure
        end_run(previous, completed)
      end

      # A confirmation crew stays booted between units. No example runs beside it, and no
      # generation is parked per failure. Keep histories separate for saved clash reports.
      def run_one(index, worker_id:)
        @reusable = true
        @worker_id = worker_id
        @queue = WorkQueue.new(@scheduler, [index], 1)
        @slots.transform_values!(&:dup)
        @slots.each_value do |slot|
          slot.history = []
          slot.last = -1
          dispatch(slot)
        end
        run
      end

      def park_confirmation
        @reusable = false
        @slots.each_value { |slot| dispatch(slot) }
        run unless @slots.empty?
      end

      private

      def resting? = @slots.empty? || (@reusable && @slots.each_value.all? { |slot| slot.state == :idle })

      def end_run(previous, completed)
        if @reusable && completed && resting?
          trap('INT', previous || 'DEFAULT')
        else
          Termination.held_back { dismiss(previous) }
        end
      end

      def idle?(slot) = @reusable && slot.backlog.empty? && !stopped?

      def tests(index) = index ? @scheduler.tests(index) : 0

      def free_id = @worker_id || super

      def listen
        patience = vacancies? && @queue.guesswork? ? HIRING_SECONDS : REAP_SECONDS
        hear(patience)
        return if @teardown&.expired?

        reap if clock >= @next_reap
        hire
      end

      # Takes in what the workers have to say, a message from each, or waits that long for one.
      def hear(patience)
        ready, = IO.select(@slots.keys, nil, nil, patience)
        ready&.each do |io|
          break if @teardown&.expired?

          receive(@slots.fetch(io))
        end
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

      def read_worker_message(slot)
        slot.wire.read_message(bounded: !@teardown.nil?) { slot.ended? || @teardown&.expired? }
      end

      def receive(slot)
        type, *body = read_worker_message(slot)
        return if type.nil? && @teardown&.expired?

        case type
        when :ready then welcome(slot, *body)
        when :unfit then excuse(slot, *body)
        when :trace then @lookout.trace(slot.backlog.first, slot.place, *body)
        when :done then complete(slot, *body)
        when :lost then lose(slot, *body)
        else receive_exit(slot, type, body)
        end
      end

      def receive_exit(slot, type, body)
        case type
        when :parked then park(slot)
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

      def dispatch(slot)
        indexes = stopped? || slot.status ? [] : take(slot)
        slot.since = clock
        slot.said = 0
        slot.backlog.concat(indexes)
        if idle?(slot)
          slot.state = :idle
          return
        end

        slot.state = slot.backlog.empty? ? :leaving : :working
        indexes << (@teardown ? Wire::PARK : Wire::STOP) if slot.state == :leaving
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

      def park(slot)
        return bury(slot) unless @teardown

        slot.state = :parked
        @teardown.park(slot)
        @slots.delete(slot.wire.io)
      end

      def lost_worker(slot)
        @teardown ? @teardown.lost(slot) : Hooks.run(:worker_lost, slot.id)
      end

      def report_loss(slot, reason)
        index = finish(slot)
        @verdicts.take(Verdicts::Answer.lost(index, slot, reason, clock - slot.since))
      end

      def stopped? = @verdicts.ended? || @verdicts.paused? || @interrupts.positive?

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

        lost_worker(slot)
        reason = "worker #{slot.id} died (#{slot.status})#{Aftermath.cause(slot.status)}"
        return if @interrupts > 1
        raise BootError, "#{reason} while starting" if slot.state == :booting

        @queue.put_back(slot.backlog.drop(1))
        report_death(slot, reason)
        start(slot.id) if vacancies? && !stopped?
      end

      # All its tests have been reported. What then runs are handlers they have registered.
      def check_exit(slot)
        lost_worker(slot) unless slot.left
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
        return escape if @interrupts > 1

        @teardown&.interrupted!
        tell(Wire::INTERRUPT)
        @verdicts.interrupted
      end

      def escape
        signal('KILL')
        @teardown&.cancel!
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
