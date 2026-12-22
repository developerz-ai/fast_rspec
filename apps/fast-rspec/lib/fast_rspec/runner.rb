# frozen_string_literal: true

module FastRspec
  # Runs units of work on every core. Knows nothing about RSpec or Minitest: a frontend hands
  # it a driver and gets each unit's payload back in the parent.
  #
  # Driver contract:
  #   units                          Array of opaque units, identical in every process
  #   id(unit)                       stable String, keys the runtime log
  #   weight(unit)                   relative cost guess used until the runtime log knows better
  #   exclusive?(unit)               true when it touches process-global state; the thread pool
  #                                  then runs it alone, after everything else
  #   boot(worker_id)                in the worker, before its first unit
  #   call(unit)                     in the worker; returns a Marshal-able payload. Raising reports
  #                                  the unit as crashed. Runs again in a new process if its
  #                                  worker process was killed
  #   shutdown                       in the worker, after its last unit; Marshal-able payload or nil
  #   result(unit, payload, worker)  in the parent; return :stop to dispatch nothing more
  #   crashed(unit, reason, worker)  in the parent; the unit has no payload and will not be retried.
  #                                  A nil unit means the worker died shutting down: fail the run
  #   finished(payload, worker)      in the parent; what `shutdown` returned
  module Runner
    class BootError < Error; end

    autoload :ForkPool,   'fast_rspec/runner/fork_pool'
    autoload :Hooks,      'fast_rspec/runner/hooks'
    autoload :RuntimeLog, 'fast_rspec/runner/runtime_log'
    autoload :Scheduler,  'fast_rspec/runner/scheduler'
    autoload :SerialPool, 'fast_rspec/runner/serial_pool'
    autoload :Supervisor, 'fast_rspec/runner/supervisor'
    autoload :ThreadCrew, 'fast_rspec/runner/thread_crew'
    autoload :ThreadPool, 'fast_rspec/runner/thread_pool'
    autoload :Wire,       'fast_rspec/runner/wire'
    autoload :Worker,     'fast_rspec/runner/worker'

    # Below this many seconds of known work a second process costs more than it saves.
    WORTH_FORKING = 0.5

    class << self
      # The worker slot this process or thread runs in; nil in the parent and in serial runs.
      # Threads a test starts belong to its worker: they join its thread's ThreadGroup.
      def worker_id = Thread.current.group.instance_variable_get(:@fast_rspec_worker_id) || @worker_id

      def enter_worker(id, thread: false)
        return @worker_id = id unless thread

        ThreadGroup.new.add(Thread.current).instance_variable_set(:@fast_rspec_worker_id, id)
      end

      def run(driver, config: FastRspec.configuration)
        log = RuntimeLog.default
        pool = pool_for(driver, config, log)
        pool.run(driver, Scheduler.new(driver, log))
        log.save if driver.units.size > 1 # one unit has nothing to be scheduled against
      end

      # What `run` would use; frontends ask before loading to pick a reporter strategy.
      def pool_for(driver, config = FastRspec.configuration, log = RuntimeLog.default)
        size = [config.workers, driver.units.size].min
        return SerialPool.new if size < 2 || (!config.workers_forced? && too_small?(driver, log))

        case config.pool
        when :fork then ForkPool.new(size)
        when :thread then ThreadPool.new(size)
        else raise ArgumentError, "unknown pool #{config.pool.inspect} (fork or thread)"
        end
      end

      private

      def too_small?(driver, log)
        total = driver.units.sum { |unit| log[driver.id(unit)] || (return false) }
        total < WORTH_FORKING
      end
    end
  end
end
