# frozen_string_literal: true

module FastRspec
  module Runner
    # Parent side of the process pools. Idle workers are handed the next unit; a worker that
    # dies has its unit retried once in a fresh worker, then reported as crashed.
    class Supervisor
      Slot = Struct.new(:id, :pid, :wire, :current, :history, :state)

      # How often to look for workers that died without their socket closing (a process the test
      # left behind can hold it open).
      REAP_SECONDS = 0.5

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
        @stopped = false
      end

      def run
        previous = trap('INT') { interrupt }
        [@size, @queue.size].min.times { |id| start(id) }
        listen until @slots.empty?
        raise Interrupt if @interrupts.positive?
      ensure
        trap('INT', previous || 'DEFAULT')
        kill
        @slots.each_value { |slot| Process.wait(slot.pid) }
      end

      private

      def start(id)
        pid, wire = @start.call(id)
        @slots[wire.io] = Slot.new(id, pid, wire, nil, [], :booting)
      end

      def listen
        ready, = IO.select(@slots.keys, nil, nil, REAP_SECONDS)
        return reap unless ready

        ready.each { |io| receive(@slots.fetch(io)) }
      end

      # Only when every socket is quiet, so whatever a worker managed to send was read first.
      def reap
        @slots.values.each do |slot| # rubocop:disable Style/HashEachMethods -- `bury` changes @slots
          _, status = Process.wait2(slot.pid, Process::WNOHANG)
          bury(slot, status) if status
        end
      end

      def receive(slot)
        type, body, seconds = slot.wire.read_message
        case type
        when :ready then dispatch(slot)
        when :done then complete(slot, body, seconds)
        when :lost then lose(slot, body)
        when :bye
          retire(slot)
          @driver.finished(body, slot)
        when :fatal then raise BootError, "worker #{slot.id} failed to start: #{body}"
        else bury(slot)
        end
      end

      def dispatch(slot)
        index = @queue.shift
        slot.current = index
        slot.state = index ? :working : :leaving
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

      def stop
        @stopped = true
        @queue.clear
      end

      def retire(slot, status = nil)
        @slots.delete(slot.wire.io)
        slot.wire.close
        status || Process.wait2(slot.pid).last
      end

      def bury(slot, status = nil)
        status = retire(slot, status)
        reason = "worker #{slot.id} died (#{status})"
        return if @interrupts > 1
        raise BootError, "#{reason} while starting" if slot.state == :booting

        retry_unit(slot.current) || report_death(slot, reason)
        start(slot.id) unless @queue.empty?
      end

      def retry_unit(index)
        return if index.nil? || @stopped || @retried[index]

        @retried[index] = true
        @queue.unshift(index)
      end

      def report_death(slot, reason)
        reason += ' while shutting down' unless slot.current
        @driver.crashed(slot.current && @driver.units[slot.current], reason, slot)
      end

      # First Ctrl-C finishes the units in flight and reports; the second stops at once.
      def interrupt
        @interrupts += 1
        stop
        kill if @interrupts > 1
      end

      # Safe inside the trap: only signals. The loop, or `run` on its way out, does the reaping.
      def kill
        @slots.each_value do |slot|
          Process.kill('KILL', slot.pid)
        rescue Errno::ESRCH
          next # already gone
        end
      end
    end
  end
end
