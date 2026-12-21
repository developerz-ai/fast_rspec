# frozen_string_literal: true

require 'io/wait'

module FastRspec
  module Runner
    # Parent side of the process pools. Idle workers are handed the next unit; a worker that
    # dies has its unit retried once in a fresh worker, then reported as crashed.
    class Supervisor
      Slot = Struct.new(:id, :pid, :wire, :current, :history, :state, :status)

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
        @next_reap = clock + REAP_SECONDS
      end

      def run
        previous = trap('INT') { interrupt }
        [@size, @queue.size].min.times { |id| start(id) }
        listen until @slots.empty?
        raise Interrupt if @interrupts.positive?
      ensure
        trap('INT', previous || 'DEFAULT')
        kill
        @slots.each_value { |slot| slot.status || Process.wait(slot.pid) }
      end

      private

      def start(id)
        pid, wire = @start.call(id)
        @slots[wire.io] = Slot.new(id, pid, wire, nil, [], :booting)
      end

      def listen
        ready, = IO.select(@slots.keys, nil, nil, REAP_SECONDS)
        ready&.each { |io| receive(@slots.fetch(io)) }
        reap if clock >= @next_reap
      end

      # A dead worker is buried once everything it managed to send has been read.
      def reap
        @next_reap = clock + REAP_SECONDS
        @slots.values.each do |slot| # rubocop:disable Style/HashEachMethods -- `bury` changes @slots
          slot.status ||= Process.wait2(slot.pid, Process::WNOHANG)&.last
          bury(slot) if slot.status && !slot.wire.io.wait_readable(0)
        end
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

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
        index = @queue.shift unless stopped? || slot.status
        slot.current = index
        slot.state = index ? :working : :leaving
        slot.history << @driver.units[index] if index
        slot.wire.send_index(index || Wire::STOP)
      rescue Wire::Closed
        nil # it died after its last answer; the closed socket is the next thing we read
      end

      def complete(slot, payload, seconds)
        unit = @driver.units[slot.current]
        @scheduler.record(unit, seconds)
        @stopped = true if @driver.result(unit, payload, slot) == :stop
        dispatch(slot)
      end

      # Without a unit it was the farewell that got lost; the worker's exit is reported next.
      def lose(slot, reason)
        return unless slot.current

        @driver.crashed(@driver.units[slot.current], reason, slot)
        dispatch(slot)
      end

      def stopped? = @stopped || @interrupts.positive?

      # Waits before forgetting the slot: a worker stuck on its way out can still be interrupted.
      def retire(slot)
        slot.status ||= Process.wait2(slot.pid).last
        @slots.delete(slot.wire.io)
        slot.wire.close
      end

      def bury(slot)
        retire(slot)
        reason = "worker #{slot.id} died (#{slot.status})"
        return if @interrupts > 1
        raise BootError, "#{reason} while starting" if slot.state == :booting

        retry_unit(slot.current) || report_death(slot, reason)
        start(slot.id) unless stopped? || @queue.empty?
      end

      def retry_unit(index)
        return if index.nil? || stopped? || @retried[index]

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
        kill if @interrupts > 1
      end

      # Safe inside the trap: only signals. The loop, or `run` on its way out, does the reaping.
      def kill
        @slots.each_value do |slot|
          next if slot.status

          Process.kill('KILL', slot.pid)
        rescue Errno::ESRCH
          next # already gone
        end
      end
    end
  end
end
