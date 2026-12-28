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
        @confirmation = nil
        @verdicts = Verdicts.new(driver, scheduler)
        deferred = driver.respond_to?(:defer_fork_shutdown?) && driver.defer_fork_shutdown?
        # One live crew and one retired crew at most, including retries and exclusive work.
        @teardown = Supervisor::Teardown.new(@verdicts, limit: size * 2) if deferred
        Hooks.with_deferred_shutdown(deferred) { run_all(*scheduler.divide, prepared) }
      ensure
        @teardown = nil
      end

      private

      def prepare(seconds)
        Hooks.run(:before_fork, size, seconds)
        load_for_workers
        # What is garbage or young when the workers are forked, each of them would have to deal with by itself,
        # copying the pages it is on. No `Process.warmup`: it moves objects, and a C extension that has kept the
        # address of one, as many old ones do, crashes the worker.
        GC.start
      end

      # Or each of them would do it.
      def load_for_workers = [Notes, NoTerminal, Stopwatch, Wire, Worker]

      def run_all(alone, shared, prepared)
        previous = trap('INT') { stop } # for the moments between one supervisor and the next
        supervise(shared, Staffing.new(size, all: @all, every: @every), prepared: prepared)
        # In the order of a serial run, which one worker can afford.
        supervise(alone, Staffing.new(1), alone: true) if alone.any?
        confirm
      rescue Interrupt
        @verdicts.release
        raise
      rescue SignalException, StandardError
        @teardown&.abort!
        @verdicts.release
        raise
      ensure
        finish_teardown(previous)
      end

      def finish_teardown(previous)
        @confirmation&.park_confirmation
      ensure
        begin
          @teardown&.finish
        ensure
          trap('INT', previous || 'DEFAULT')
        end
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
        @verdicts.run_again do |index|
          if @teardown
            @confirmation ||= supervisor_of([], Staffing.new(1), alone: true)
            @confirmation.run_one(index, worker_id: size)
          else
            supervisor_of([index], Staffing.new(1), alone: true).run
          end
        end
      end

      def supervisor_of(indexes, staffing, **)
        build_supervisor(Supervisor, indexes, staffing, **)
      end

      def build_supervisor(type, indexes, staffing, **)
        type.new(@verdicts, staffing, indexes, teardown: @teardown, **) do |id, number|
          number ? start(id, @verdicts.driver, number: number) : start(id, @verdicts.driver)
        end
      end

      # A child that kept a sibling's socket would hide that sibling's death from the parent, so
      # each child closes the parent ends that are open when it is forked.
      def start(id, driver, number: id)
        parent, child = UNIXSocket.pair
        @parents.reject!(&:closed?)
        @parents << parent
        Hooks.run(:each_fork)
        [$stdout, $stderr].each(&:flush)
        pid = Process.fork do
          @teardown ? child_main(id, driver, child, number: number) : child_main(id, driver, child)
        end
        [pid, Wire.new(parent)]
      ensure
        child&.close
        parent&.close unless pid
      end

      def child_main(id, driver, socket, number: id)
        trap('INT', 'IGNORE') # until the worker is ready for it
        NoTerminal.install($stdin) if $stdin.tty? # a file or pipe stays
        @parents.each(&:close)
        wire = Wire.new(socket)
        leave_parents_handlers_alone(wire)
        streams = [$stdout, $stderr].map(&:dup)
        Worker.new(id, driver, wire, deferred: !@teardown.nil?, number: number).run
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

      # Without those that could not be made, in a directory that is not there say: such a one raises at any question.
      def temporary_files
        return [] if Object.autoload?(:Tempfile) || !defined?(::Tempfile)

        ObjectSpace.each_object(::Tempfile).select { |file| file.__getobj__ { nil } }
      end
    end
  end
end
