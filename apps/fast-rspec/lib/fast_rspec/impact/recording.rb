# frozen_string_literal: true

module FastRspec
  module Impact
    # One run whose tests leave behind which files they needed.
    class Recording
      attr_reader :trace

      # How many workers the user wants, if they have said so.
      attr_reader :workers

      def initialize(snapshot, workers: nil)
        @snapshot = snapshot
        @trace = Trace.new(snapshot)
        @workers = workers
        @reports = {}
        @passed = Set.new
        @unsteady = Set.new
        @decided = 0
      end

      # Before the first file of the suite is loaded.
      def start
        @trace.start
        Runner.singleton_class.prepend(Pool::Always)
        Runner.recording = self
      end

      # These are the driver's units, and the pool is about to run them.
      def begin(driver)
        @units = driver.units.map { |unit| [driver.id(unit), driver.group(unit)] }
      end

      # From a worker that has come to its end. It may be the first to have loaded a file from outside.
      def add(report)
        report.files.each { |name| @snapshot.name_of(name) }
        @reports[report.unit] = report
      end

      # What the result of a unit is.
      def decide(index, passed:)
        @decided += 1
        @passed << index if passed && !@unsteady.include?(index)
      end

      # The unit has failed, and will pass now that it has run again. Two half truths about which files it needs.
      def distrust(index) = @unsteady << index

      def began? = !@units.nil?

      def failures? = began? && @passed.size < @units.size

      # Whether no unit was left out, as after a Ctrl-C.
      def complete? = @decided == @units.size

      # By the Runner::Group, the reports of its units, and whether there is one of each and all have passed.
      def results
        @units.each_index.group_by { |index| @units[index].last }.transform_values do |indexes|
          reports = indexes.filter_map { |index| @reports[@units[index].first] }
          [reports, reports.size == indexes.size && indexes.all? { |index| @passed.include?(index) }]
        end
      end
    end
  end
end
