# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Has the log of one part of a divided suite learn how long its classes take when the part does not run
    # on the pool, which sees to that itself: on a single core, or in a Rails suite that does not call
    # `parallelize`. It goes by the tests, as those of a `parallelize_me!` class are only queued when their
    # class runs.
    class PartTimes < ::Minitest::AbstractReporter
      def initialize(partition, units, options)
        super()
        @partition = partition
        @units = units.to_h { |unit| [unit.klass.name, unit] }
        @filtered = options.values_at(:include, :filter, :exclude).any?
        @results = Hash.new { |all, name| all[name] = [] }
      end

      def record(result) = @results[result.klass] << result

      def report
        return if @partition.measured?

        sizes = @units.values.to_h { |unit| [unit.group, unit.names.size] }
        ledger = Runner::Ledger.new(Runner::RuntimeLog.default, sizes, filtered: @filtered)
        @results.each { |name, results| enter(ledger, @units[name].group, results) if @units.key?(name) }
        ledger.save
      end

      private

      def enter(ledger, group, results)
        notes = Runner::Notes.new
        notes.failed! if results.any? { |result| !result.passed? && !result.skipped? }
        results.each { |result| notes.took(result.name, result.time) }
        ledger.add(group, results.size, results.sum(&:time), notes)
      end
    end
  end
end
