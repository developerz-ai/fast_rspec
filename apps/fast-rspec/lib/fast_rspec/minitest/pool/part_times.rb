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
        @units = units.to_h { |unit| [unit.klass.name, unit] }
        @filtered = options.values_at(:include, :filter, :exclude).any?
        @times = Hash.new { |all, name| all[name] = Times.new(0, 0.0, Runner::Notes.new) }
      end

      def record(result)
        times = @times[result.klass]
        times.tests += 1
        times.seconds += result.time
        times.notes.took(result.name, result.time)
        times.notes.failed! unless result.passed? || result.skipped?
      end

      def report
        return if @partition.measured?

        sizes = @units.values.to_h { |unit| [unit.group, unit.names.size] }
        ledger = Runner::Ledger.new(Runner::RuntimeLog.default, sizes, filtered: @filtered)
        @times.each { |name, times| ledger.add(@units[name].group, *times) if @units.key?(name) }
        ledger.save
      end
    end
  end
end
