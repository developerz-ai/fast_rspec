# frozen_string_literal: true

module FastRspec
  module Runner
    # Parent side of the process pools. Idle workers are handed the next unit; a worker that
    # dies has its unit retried once in a fresh worker, then reported as crashed.
    class Supervisor
      Slot = Struct.new(:id, :pid, :wire, :current, :history)

      # `start` is called with a worker id and returns [pid, wire].
      def initialize(size, driver, scheduler, &start)
        @size = size
        @driver = driver
        @scheduler = scheduler
        @start = start
        @queue = scheduler.order
        @retried = {}
        @slots = {}
        @interrupts = 0
      end

      def run
        previous = trap('INT') { interrupt }
        [@size, @queue.size].min.times { |id| start(id) }
        listen until @slots.empty?
        raise Interrupt if @interrupts.positive?
      ensure
        trap('INT', previous || 'DEFAULT')
        kill
      end

      private

      def start(id)
        pid, wire = @start.call(id)
        @slots[wire.io] = Slot.new(id, pid, wire, nil, [])
      end

      def listen
        ready, = IO.select(@slots.keys)
        ready.each { |io| receive(@slots.fetch(io)) }
      end

      def receive(slot)
        type, body, seconds = slot.wire.read_message
        case type
        when :ready then dispatch(slot)
        when :done then complete(slot, body, seconds)
        when :lost then lose(slot, body)
        when :bye then retire(slot) { @driver.finished(body, slot) }
        when :fatal then raise BootError, "worker #{slot.id} failed to start: #{body}"
        else bury(slot)
        end
      end

      def dispatch(slot)
        index = @queue.shift
        slot.current = index
        slot.history << @driver.units[index] if index
        slot.wire.send_index(index || Wire::STOP)
      rescue Errno::EPIPE
        nil # it died after its last answer; the closed socket is the next thing we read
      end

      def complete(slot, payload, seconds)
        unit = @driver.units[slot.current]
        @scheduler.record(unit, seconds)
        stop if @driver.result(unit, payload, slot) == :stop
        dispatch(slot)
      end

      def lose(slot, reason)
        @driver.crashed(@driver.units[slot.current], reason, slot)
        dispatch(slot)
      end

      def stop = @queue.clear

      def retire(slot)
        @slots.delete(slot.wire.io)
        slot.wire.close
        status = Process.wait2(slot.pid).last
        yield status
      end

      def bury(slot)
        retire(slot) do |status|
          index = slot.current
          next unless index

          if @interrupts.zero? && !@retried[index]
            @retried[index] = true
            @queue.unshift(index)
          else
            @driver.crashed(@driver.units[index], "worker #{slot.id} died (#{status})", slot)
          end
        end
        start(slot.id) unless @queue.empty?
      end

      # First Ctrl-C finishes the units in flight and reports; the second stops at once.
      def interrupt
        @interrupts += 1
        stop
        kill if @interrupts > 1
      end

      def kill
        @slots.each_value do |slot|
          Process.kill('KILL', slot.pid)
          Process.wait(slot.pid)
        rescue Errno::ESRCH, Errno::ECHILD
          next # already gone
        end
      end
    end
  end
end
