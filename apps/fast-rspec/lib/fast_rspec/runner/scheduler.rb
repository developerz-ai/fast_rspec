# frozen_string_literal: true

module FastRspec
  module Runner
    # Longest unit first, so no worker is left holding a long one at the end. Equal costs keep
    # the driver's (seeded) order: the same seed dispatches in the same order.
    class Scheduler
      attr_reader :log

      def initialize(driver, log)
        @driver = driver
        @log = log
      end

      def order
        units = @driver.units
        scale = seconds_per_weight(units)
        costs = units.map { |unit| @log[@driver.id(unit)] || (@driver.weight(unit) * scale) }
        units.each_index.sort_by { |index| [-costs[index], index] }
      end

      def record(unit, seconds) = @log.record(@driver.id(unit), seconds)

      private

      # Puts units the log has never seen on the same scale as the ones it has.
      def seconds_per_weight(units)
        known = units.select { |unit| @log[@driver.id(unit)] }
        weight = known.sum { |unit| @driver.weight(unit) }
        weight.zero? ? 1.0 : known.sum { |unit| @log[@driver.id(unit)] } / weight
      end
    end
  end
end
