# frozen_string_literal: true

module FastRspec
  module Runner
    # No processes, no serialisation: the parent is the worker. Units run in the driver's own
    # order so a serial run is ordered exactly like upstream's.
    class SerialPool
      Slot = Struct.new(:id, :history)

      def size = 1

      def run(driver, scheduler)
        slot = Slot.new(nil, [])
        driver.boot(nil)
        driver.units.each do |unit|
          slot.history << unit
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          payload = driver.call(unit)
          scheduler.record(unit, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
          break if driver.result(unit, payload, slot) == :stop
        end
        driver.finished(driver.shutdown, slot)
      end
    end
  end
end
