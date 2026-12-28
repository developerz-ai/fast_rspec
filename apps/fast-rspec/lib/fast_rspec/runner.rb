# frozen_string_literal: true

module FastRspec
  # Runs units of work on every core. Knows nothing about RSpec or Minitest: a frontend hands
  # it a driver and gets each unit's payload back in the parent.
  #
  # Driver contract:
  #   units                          Array of opaque units, identical in every process
  #   id(unit)                       String that names the unit to people
  #   group(unit)                    the Group it is all or a part of
  #   weight(unit)                   the number of its tests
  #   tests(unit)                    their names, unique within the group
  #   filtered?                      true when options pick only some of each group's tests
  #   random_order?                  true when a seed decides the order of the units, so that none
  #                                  can count on what has run before it
  #   failed_before?(unit)           true when the frontend knows of a failure in it from the last run
  #   exclusive?(unit)               true when it shares something with other units, such as the
  #                                  state of the process with threads; it then runs alone, after
  #                                  everything else
  #   fail_fast?                     true when a failure may end the run, so that it has to be
  #                                  confirmed at once
  #   boot(worker_id)                in the worker, before its first unit. Raises Unfit if it can run none
  #   unfit(payload)                 in the parent; that of an Unfit worker if all of them were, so that nothing
  #                                  can run. Only for drivers that raise it
  #   call(unit, notes)              in the worker; returns a Marshal-able payload, and tells the
  #                                  Notes of failures and slow tests. Raising reports the unit as
  #                                  crashed. Runs again in a new process if its worker process was
  #                                  killed
  #   test_on(thread)                the name of the test that this thread is running, or nil. Asked by
  #                                  another thread, or in a signal handler
  #   stop_early                     in the signal handler of a worker process, after Ctrl-C: have
  #                                  `call` return as soon as upstream would end the run
  #   signalled                      there, too, for a SIGINT that a test has sent to its own process:
  #                                  do what upstream does then
  #   assertions                     the classes of what a failed expectation raises, if they are no
  #                                  StandardErrors
  #   heeds_exit_status?             whether upstream's exit status is that of an exit handler which a
  #                                  test has registered, if it raises or calls `exit`
  #   shutdown                       in the worker, after its last unit; Marshal-able payload or nil
  #   cleans_up_last?                whether `shutdown` may delete what other workers still use, so that it
  #                                  has to wait until no unit runs. Only asked for worker processes
  #   result(unit, payload, worker)  in the parent; return :stop to dispatch nothing more
  #   crashed(unit, reason, worker)  in the parent; the unit has no payload and will not be retried.
  #                                  A nil unit means the worker died shutting down: fail the run
  #   held(unit, payload, soon)      in the parent; the unit has failed and will run again, alone: once
  #                                  all others are done, or if `soon` those that are running. Either
  #                                  of the two methods above is called then. See Verdicts. `call` may
  #                                  then leave out tests whose first result will do: return the
  #                                  seconds that the others took, or else nil. No payload if it crashed
  #   compare(unit, first, second)   in the parent; the payloads of a unit that failed and has run again,
  #                                  alone. Returns the one to go by, in which has failed what did so
  #                                  both times, whether that is anything, and if something passed
  #                                  this time one line on how it had failed, or else nil. Last, true
  #                                  if the second run has ended before it came to all that had failed
  #   finished(payload, worker)      in the parent; what `shutdown` returned
  #   interrupted                    in the parent's signal handler, after the first Ctrl-C
  module Runner
    class BootError < Error; end

    # What the suite does before its tests has failed in this worker, though it may pass in others.
    class Unfit < Error
      attr_reader :payload

      def initialize(message, payload)
        super(message)
        @payload = payload
      end
    end

    # What the runtime log keeps: a test class or a top-level example group. `name` is unique in the
    # `file`, and both are the same next time.
    Group = Struct.new(:file, :name)

    autoload :Aftermath,  'fast_rspec/runner/aftermath'
    autoload :Deadlocks,  'fast_rspec/runner/deadlocks'
    autoload :Estimates,  'fast_rspec/runner/estimates'
    autoload :FailedTests, 'fast_rspec/runner/failed_tests'
    autoload :ForkPool,   'fast_rspec/runner/fork_pool'
    autoload :Headcount,  'fast_rspec/runner/headcount'
    autoload :Hooks,      'fast_rspec/runner/hooks'
    autoload :Ledger,     'fast_rspec/runner/ledger'
    autoload :Lookout,    'fast_rspec/runner/lookout'
    autoload :Machine,    'fast_rspec/runner/machine'
    autoload :Notes,      'fast_rspec/runner/notes'
    autoload :NoTerminal, 'fast_rspec/runner/no_terminal'
    autoload :ParallelJob, 'fast_rspec/runner/parallel_job'
    autoload :Partition,  'fast_rspec/runner/partition'
    autoload :Report,     'fast_rspec/runner/report'
    autoload :Room,       'fast_rspec/runner/room'
    autoload :RuntimeLog, 'fast_rspec/runner/runtime_log'
    autoload :Scheduler,  'fast_rspec/runner/scheduler'
    autoload :SerialPool, 'fast_rspec/runner/serial_pool'
    autoload :Staffing,   'fast_rspec/runner/staffing'
    autoload :Stopwatch,  'fast_rspec/runner/stopwatch'
    autoload :Supervisor, 'fast_rspec/runner/supervisor'
    autoload :Surroundings, 'fast_rspec/runner/surroundings'
    autoload :ThreadCrew, 'fast_rspec/runner/thread_crew'
    autoload :ThreadPool, 'fast_rspec/runner/thread_pool'
    autoload :Timings,    'fast_rspec/runner/timings'
    autoload :UserCache,  'fast_rspec/runner/user_cache'
    autoload :Verdicts,   'fast_rspec/runner/verdicts'
    autoload :Wire,       'fast_rspec/runner/wire'
    autoload :WarmUp,     'fast_rspec/runner/warm_up'
    autoload :Watchman,   'fast_rspec/runner/watchman'
    autoload :Worker,     'fast_rspec/runner/worker'
    autoload :WorkerSlot, 'fast_rspec/runner/worker_slot'
    autoload :WorkQueue,  'fast_rspec/runner/work_queue'

    class << self
      # The worker slot this process or thread runs in; nil in the parent and in serial runs.
      # Threads a test starts belong to its worker.
      def worker_id = WorkerGroup.current.instance_variable_get(:@fast_rspec_worker_id) || @worker_id

      def enter_worker(id, thread: false)
        return @worker_id = id unless thread

        WorkerGroup.enter.instance_variable_set(:@fast_rspec_worker_id, id)
      end

      # Takes a variable that is meant for this run out of the environment, and nothing that the tests may start
      # finds it: not with Bundler.with_unbundled_env either, which brings back the one that Bundler has kept.
      def take_variable(name)
        ::Bundler::ORIGINAL_ENV.delete(name) if defined?(::Bundler::ORIGINAL_ENV)
        ENV.delete(name)
      end

      # Tells the user something on the side. Projects make an exception of every warning, and `warn`
      # says nothing under -W0.
      def say(message, stream = $stderr) = stream.puts("fast_rspec: #{message}")

      # While tests run, when a row of dots may be waiting for its end.
      def interject(message, stream = $stderr) = stream.puts("\nfast_rspec: #{message}")

      # After Ctrl-C, if it takes a while. The second one does not wait.
      def mention_waiting_for(units, driver)
        names = units.map { |unit| driver.id(unit) }.join(', ')
        interject "waiting for #{names}. Interrupt again to stop at once." unless units.empty?
      end

      # `pool` is what `pool_for` returned, for a frontend that had to know beforehand.
      def run(driver, scheduler, pool = pool_for(driver, scheduler))
        pool.run(driver, scheduler)
        scheduler.save
      end

      def pool_for(driver, scheduler, config = FastRspec.configuration)
        choose_pool(driver, scheduler, config).tap do |pool|
          FastRspec.debug { Headcount.of(pool, driver.units.size, config) }
        end
      end

      private

      def choose_pool(driver, scheduler, config)
        pool = pool_for_the_work(driver, scheduler, config)
        workers = pool.kind == :fork ? Room.workers(pool.size) : pool.size
        return pool if workers == pool.size

        limit = "a limit on processes and threads (ulimit -u, or the container's) leaves room for"
        return ForkPool.new(workers).tap { say "#{limit} #{workers} of #{pool.size} workers" } if workers > 1

        say "#{limit} this process only, so it runs the tests itself, one after another"
        SerialPool.new
      end

      def pool_for_the_work(driver, scheduler, config)
        return ForkPool.new(config.workers, every: true) if every_worker?(driver, config)

        size = [config.workers, driver.units.size].min
        return SerialPool.new if size < 2 || !(config.workers_forced? || worth_dividing?(scheduler, size))

        case config.pool
        when :fork then ForkPool.new(config.workers_forced? ? size : [size, room].min, all: config.workers_forced?)
        when :thread then ThreadPool.new(size)
        else
          Environment.stop if config.misnamed_pool? # which has been said
          raise ArgumentError, "unknown pool #{config.pool.inspect} (fork or thread)"
        end
      end

      # On threads nothing is set up for each worker.
      def every_worker?(driver, config) = config.every_worker && config.pool == :fork && driver.units.any?

      # What has never been measured may take long.
      def worth_dividing?(scheduler, size)
        return true unless scheduler.measured?

        staffing = Staffing.new(size)
        work = [scheduler.total_at_worst, scheduler.tests_in_total]
        return true if staffing.worth_dividing?(*work, scheduler.setup)

        scheduler.doubt_setup if staffing.worth_dividing?(*work)
        false
      end

      # The number of workers there is memory for, should each end up with a copy of everything.
      def room
        machine = Machine.new
        free = machine.free_memory
        own = machine.own_memory
        free && own ? (free / own).clamp(1..) : Float::INFINITY
      end
    end
  end
end
