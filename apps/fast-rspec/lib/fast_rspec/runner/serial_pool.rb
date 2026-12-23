# frozen_string_literal: true

module FastRspec
  module Runner
    # No processes, no serialisation: the parent is the worker. Units run in the driver's own
    # order so a serial run is ordered exactly like upstream's.
    class SerialPool
      Slot = Struct.new(:id, :history)

      def size = 1
      def kind = :serial

      # Nothing has run beside or before a unit that would not have upstream.
      def verdicts = nil

      def run(driver, scheduler)
        slot = Slot.new(nil, [])
        stopwatch = Stopwatch.new
        driver.boot(nil)
        driver.units.each_with_index do |unit, index|
          slot.history << unit
          notes = Notes.new(first: index.zero?)
          payload, seconds = stopwatch.time { driver.call(unit, notes) }
          scheduler.record(index, seconds, notes)
          break if driver.result(unit, payload, slot) == :stop
        end
        driver.finished(driver.shutdown, slot)
      end
    end
  end
end
