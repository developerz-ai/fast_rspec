# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Has the log of one part of a divided suite learn how long its classes take when the part does not run
    # on the pool, which sees to that itself: on a single core, or in a Rails suite that does not call
    # `parallelize`. It goes by the tests, as those of a `parallelize_me!` class are only queued when their
    # class runs.
    class PartTimes < ::Minitest::AbstractReporter
      # Of one class, so far.
      Times = Struct.new(:tests, :seconds, :notes)

      def initialize(partition, units, options)
        super()
        @partition = partition
        @units = units.group_by { |unit| unit.klass.name }
        @filtered = options.values_at(:include, :filter, :exclude).any?
        @times = Hash.new { |all, unit| all[unit] = Times.new(0, 0.0, Runner::Notes.new) }.compare_by_identity
      end

      def record(result)
        return unless (unit = unit_of(result))

        times = @times[unit]
        times.tests += 1
        times.seconds += result.time
        times.notes.took(result.name, result.time)
        times.notes.failed! unless result.passed? || result.skipped?
      end

      def report
        return if @partition.measured?

        sizes = @units.values.flatten(1).to_h { |unit| [unit.group, unit.names.size] }
        ledger = Runner::Ledger.new(Runner::RuntimeLog.default, sizes, filtered: @filtered)
        @times.each { |unit, times| ledger.add(unit.group, *times) }
        ledger.save
      end

      private

      # Several classes may have the name, as every file can say `describe Invoice`. Then it is the one whose test
      # is where the result's is.
      def unit_of(result)
        units = @units.fetch(result.klass, [])
        return units.first if units.size < 2

        units.find do |unit|
          suite = unit.klass
          suite.method_defined?(result.name) &&
            suite.instance_method(result.name).source_location == result.source_location
        end
      end
    end
  end
end
