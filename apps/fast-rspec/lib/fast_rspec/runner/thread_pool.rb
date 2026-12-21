# frozen_string_literal: true

module FastRspec
  module Runner
    # JRuby and TruffleRuby's pool: no GVL, so threads use every core, and one warm JIT serves
    # all of them. Units that touch process-global state run alone once the others are done.
    # Results are delivered one at a time.
    class ThreadPool
      Slot = Struct.new(:id, :history)

      attr_reader :size

      def initialize(size)
        @size = size
      end

      def run(driver, scheduler)
        @lock = Mutex.new
        @stopped = false
        slots = Array.new(size) { |id| Slot.new(id, []) }
        exclusive, shared = scheduler.order.partition { |index| driver.exclusive?(driver.units[index]) }
        queue = Thread::Queue.new(shared).close
        slots.map { |slot| Thread.new { work(slot, driver, scheduler, queue) } }.each(&:join)
        Thread.new { wind_down(slots, driver, scheduler, exclusive) }.join
      end

      private

      def work(slot, driver, scheduler, queue)
        Runner.enter_worker(slot.id, thread: true)
        @lock.synchronize { boot(slot, driver) }
        drain(slot, driver, scheduler, queue)
      end

      def wind_down(slots, driver, scheduler, exclusive)
        drain(slots.first, driver, scheduler, Thread::Queue.new(exclusive).close)
        slots.each { |slot| finish(slot, driver) }
      end

      def drain(slot, driver, scheduler, queue)
        Runner.enter_worker(slot.id, thread: true)
        while !@stopped && (index = queue.pop)
          unit = driver.units[index]
          slot.history << unit
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          payload = driver.call(unit)
          seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          @lock.synchronize { @stopped = true if deliver(unit, payload, seconds, slot, driver, scheduler) == :stop }
        end
      end

      def boot(slot, driver)
        Hooks.run(:worker_boot, slot.id)
        driver.boot(slot.id)
      end

      def deliver(unit, payload, seconds, slot, driver, scheduler)
        scheduler.record(unit, seconds)
        driver.result(unit, payload, slot)
      end

      def finish(slot, driver)
        Runner.enter_worker(slot.id, thread: true)
        driver.finished(driver.shutdown, slot)
        Hooks.run(:worker_exit, slot.id)
      end
    end
  end
end
