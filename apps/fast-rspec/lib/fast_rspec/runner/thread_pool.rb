# frozen_string_literal: true

require 'English'

module FastRspec
  module Runner
    # JRuby and TruffleRuby's pool: no GVL, so threads use every core, and one warm JIT serves
    # all of them. The calling thread hands out units and receives every result; each worker
    # thread boots, runs and shuts down its own slot. Units that touch process-global state then
    # run on the calling thread, one at a time, once the worker threads are gone: such code tends
    # to expect the main thread too.
    class ThreadPool
      Slot = Struct.new(:id, :history, :inbox, :current)

      attr_reader :size

      def initialize(size)
        @size = size
      end

      def run(driver, scheduler)
        @driver = driver
        @scheduler = scheduler
        @stopped = false
        exclusive, shared = scheduler.order.partition { |index| driver.exclusive?(driver.units[index]) }
        run_shared(shared) unless shared.empty?
        run_exclusive(exclusive) unless exclusive.empty? || @stopped
      end

      private

      def run_shared(queue)
        @queue = queue
        @events = Thread::Queue.new
        @booting = Mutex.new
        @alive = 0
        [size, queue.size].min.times { |id| start(id) }
        receive(*@events.pop) while @alive.positive?
        raise @failure if @failure
      end

      def start(id)
        @alive += 1
        slot = Slot.new(id, [], Thread::Queue.new, nil)
        Thread.new { work(slot) }.report_on_exception = false
      end

      # The `ensure` reports a thread that ends early, by an error or by `Thread.exit` in a test.
      def work(slot)
        booted = finished = false
        boot(slot)
        booted = true
        @events << [:ready, slot]
        serve(slot)
        payload = shutdown(slot)
        finished = true
      ensure
        @events << (finished ? [:bye, slot, payload] : [:died, slot, $ERROR_INFO, booted])
      end

      def serve(slot)
        while (index = slot.inbox.pop)
          payload, seconds = measure(index)
          @events << [:done, slot, payload, seconds]
        end
      end

      def receive(event, slot, payload = nil, detail = nil)
        case event
        when :ready then dispatch(slot)
        when :done then complete(slot, payload, detail)
        when :bye then retire { @driver.finished(payload, slot) }
        when :died then retire { bury(slot, payload, booted: detail) }
        end
      end

      def dispatch(slot)
        slot.current = @queue.shift
        slot.history << @driver.units[slot.current] if slot.current
        slot.inbox << slot.current
      end

      def complete(slot, payload, seconds)
        deliver(slot, payload, seconds)
        dispatch(slot)
      end

      def retire
        @alive -= 1
        yield
      end

      def bury(slot, error, booted:)
        reason = error ? "#{error.class}: #{error.message}" : 'its thread was ended'
        unless booted
          @queue.clear
          return @failure ||= BootError.new("worker #{slot.id} failed to start: #{reason}")
        end

        @driver.crashed(slot.current && @driver.units[slot.current], "worker #{slot.id} died (#{reason})", slot)
        start(slot.id) unless @queue.empty?
      end

      def run_exclusive(indexes)
        slot = Slot.new(0, [])
        boot(slot, Mutex.new)
        indexes.each do |index|
          slot.current = index
          slot.history << @driver.units[index]
          deliver(slot, *measure(index))
          break if @stopped
        end
        @driver.finished(shutdown(slot), slot)
      ensure
        Runner.enter_worker(nil, thread: true)
      end

      # One at a time: booting connects databases and loads code.
      def boot(slot, lock = @booting)
        Runner.enter_worker(slot.id, thread: true)
        lock.synchronize do
          Hooks.run(:worker_boot, slot.id)
          @driver.boot(slot.id)
        end
      end

      def shutdown(slot)
        @driver.shutdown
      ensure
        Hooks.run(:worker_exit, slot.id)
      end

      def measure(index)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        payload = @driver.call(@driver.units[index])
        [payload, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
      end

      def deliver(slot, payload, seconds)
        unit = @driver.units[slot.current]
        @scheduler.record(unit, seconds)
        return unless @driver.result(unit, payload, slot) == :stop

        @stopped = true
        @queue&.clear
      end
    end
  end
end
