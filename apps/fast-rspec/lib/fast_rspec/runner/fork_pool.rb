# frozen_string_literal: true

require 'socket'

module FastRspec
  module Runner
    # CRuby's pool: everything is loaded once in the parent and shared copy-on-write.
    class ForkPool
      # The part of the time each worker will run for that a step before the fork may take which only
      # spares them work. They would do it side by side, and as much of it as their tests need, so
      # what it saves is memory and CPU time. Everybody waits for it.
      SHARE = 0.05

      # Seconds it takes to compact and promote one object. Saves a worker up to half of the memory
      # it has for itself, and next to no time. Measured with heaps of 50,000 to 800,000.
      WARMUP = 0.000_000_3

      # What an unknown test is taken to last, in seconds, when that is all there is to go by.
      GUESS = 0.02

      # `verdicts` are those of the last run.
      attr_reader :size, :verdicts

      # At most `size` workers, exactly that many (if there are units for them) if `all`, and even
      # those that find nothing to do if `every`.
      def initialize(size, all: true, every: false)
        @size = size
        @all = all
        @every = every
      end

      def kind = :fork

      def run(driver, scheduler)
        _, prepared = Stopwatch.new.time { prepare(scheduler.total(GUESS) / size * SHARE) }
        @parents = []
        @verdicts = Verdicts.new(driver, scheduler)
        run_all(*scheduler.divide, prepared)
      end

      private

      def prepare(seconds)
        Hooks.run(:before_fork, size, seconds)
        load_for_workers
        prepare_heap(seconds)
      end

      # Or each of them would do it.
      def load_for_workers = [Notes, NoTerminal, Stopwatch, Wire, Worker]

      def run_all(alone, shared, prepared)
        previous = trap('INT') { stop } # for the moments between one supervisor and the next
        supervise(shared, Staffing.new(size, all: @all, every: @every), prepared: prepared)
        # In the order of a serial run, which one worker can afford.
        supervise(alone, Staffing.new(1), alone: true) if alone.any?
        confirm
      rescue SignalException, StandardError
        @verdicts.release
        raise
      ensure
        trap('INT', previous || 'DEFAULT')
      end

      def stop
        @verdicts.interrupted
        raise Interrupt
      end

      def supervise(indexes, staffing, **)
        supervisor = supervisor_of(indexes, staffing, **)
        supervisor.run
        while @verdicts.paused?
          confirm
          supervisor.run
        end
      end

      def confirm
        @verdicts.run_again { |index| supervisor_of([index], Staffing.new(1), alone: true).run }
      end

      def supervisor_of(indexes, staffing, **)
        Supervisor.new(@verdicts, staffing, indexes, **) { |id| start(id, @verdicts.driver) }
      end

      # What was garbage or young when the workers were forked, each of them would have to deal with
      # by itself, copying the pages it is on. Compacting on top of that takes long with a large
      # heap: only if it may take these seconds.
      def prepare_heap(seconds)
        return GC.start if seconds < GC.stat(:heap_live_slots) * WARMUP

        Process.respond_to?(:warmup) ? Process.warmup : GC.start # new in Ruby 3.3
      end

      # A child that kept a sibling's socket would hide that sibling's death from the parent, so
      # each child closes the parent ends that are open when it is forked.
      def start(id, driver)
        parent, child = UNIXSocket.pair
        @parents.reject!(&:closed?)
        @parents << parent
        Hooks.run(:each_fork)
        [$stdout, $stderr].each(&:flush)
        pid = Process.fork { child_main(id, driver, child) }
        [pid, Wire.new(parent)]
      ensure
        child&.close
        parent&.close unless pid
      end

      def child_main(id, driver, socket)
        trap('INT', 'IGNORE') # until the worker is ready for it
        NoTerminal.install($stdin) if $stdin.tty? # a file or pipe stays
        @parents.each(&:close)
        wire = Wire.new(socket)
        leave_parents_handlers_alone(wire)
        streams = [$stdout, $stderr].map(&:dup)
        Worker.new(id, driver, wire).run
      rescue Exception => e # rubocop:disable Lint/RescueException -- raised again
        @uncaught = e unless e.is_a?(SystemExit)
        raise
      ensure
        restore(streams) if streams
      end

      # A driver may have captured the output, which nobody collects after the last unit: what exit
      # handlers print goes where it would have without one.
      def restore(streams)
        [$stdout, $stderr].zip(streams) { |stream, original| stream.reopen(original) }
      rescue IOError, Errno::EBADF
        nil # a test has closed them
      end

      # Handlers run last in, first out: those that tests register come before this one, which
      # ends the process before the parent's (its reporter among them) get their turn.
      def leave_parents_handlers_alone(wire)
        worker = Process.pid
        parents_files = temporary_files
        at_exit do
          next if Process.pid != worker # a process some test has forked

          error = $! # rubocop:disable Style/SpecialGlobalVars -- the English name needs a require
          # Ruby would do so after the last handler. Not `warn`, on which some projects raise: then `exit!` would
          # not be reached.
          $stderr.puts(@uncaught.full_message) if @uncaught # rubocop:disable Style/StderrPuts
          (temporary_files - parents_files).each(&:close!) # `exit!` skips finalizers
          say_goodbye(wire)
          [$stdout, $stderr].each(&:flush)
          exit!(error.is_a?(SystemExit) ? error.status : error.nil?)
        end
      end

      # All other handlers have run, those that clean up after the worker among them.
      def say_goodbye(wire)
        wire.send_message([:left])
      rescue Wire::Closed, Wire::Broken
        nil # so the parent does it once more
      end

      def temporary_files
        Object.autoload?(:Tempfile) || !defined?(::Tempfile) ? [] : ObjectSpace.each_object(::Tempfile).to_a
      end
    end
  end
end
