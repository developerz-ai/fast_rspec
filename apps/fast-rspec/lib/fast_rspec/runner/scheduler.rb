# frozen_string_literal: true

module FastRspec
  module Runner
    # What the runtime log knows about the units of a run, and has the log learn from it.
    class Scheduler
      # Seconds that a test may well take of which nothing is known, one with a browser say.
      LONG = 1.0

      # `confirm` says whether units that fail run again, alone, and whether those that passed that
      # way in one of the last runs are kept apart from the start.
      def initialize(driver, log, confirm: true)
        @driver = driver
        @log = log
        @confirm = confirm
        @first_run = !File.file?(log.path.to_s)
        @groups = driver.units.map { |unit| driver.group(unit) }
        @tests = driver.units.map { |unit| driver.weight(unit) }
        @estimates = Estimates.new(log)
        @costs = driver.units.each_index.map { |index| estimate(index) }
        @entries = @groups.map { |group| log[group] } # looked at several times for each unit
        @ledger = Ledger.new(log, sizes, filtered: driver.filtered?)
      end

      def confirm? = @confirm

      # Which units run alone, one after another, and which beside each other.
      def divide
        apart = @groups.each_index.select { |index| apart?(index) }
        FastRspec.debug { "kept apart, as they failed beside others: #{names(apart)}" } if apart.any?
        @driver.units.each_index.partition { |index| apart?(index) || @driver.exclusive?(@driver.units[index]) }
      end

      # Whether the unit had a failure last time. For all at once, before the log learns of this run.
      def failed?(index)
        @failed ||= @groups.each_index.select { |other| failed_before?(other) }.to_h { |other| [other, true] }
        @failed.key?(index)
      end

      # What the unit is worth next to the others: seconds, or tests if nothing has been measured.
      def cost(index) = @costs[index]

      # How long the unit takes, or nil if that would be a guess.
      def seconds(index) = (@costs[index] if @entries[index])

      def tests(index) = @tests[index]

      # Whether there is anything to tell from how long the units will take: earlier runs, if only of others.
      def measured? = @estimates.measured?

      # How long the units take that need not run alone, with `guess` for each test if nothing at all
      # has been measured.
      def total(guess = 1) = divisible.sum { |index| @costs[index] } * (@estimates.measured? ? 1 : guess)

      # The same, if tests of a directory that has never been measured take long. A first run of the system tests
      # is not to be taken for a short one because the models are fast.
      def total_at_worst
        divisible.sum do |index|
          next @costs[index] if @entries[index] || !@estimates.strange?(@groups[index])

          [@costs[index], @tests[index] * LONG].max
        end
      end

      def tests_in_total = divisible.sum { |index| @tests[index] }

      # Seconds until the first worker was ready the last time there was one.
      def setup = @log[Ledger::SETUP]&.seconds || 0.0

      def record_setup(seconds) = @ledger.record_setup(seconds)
      def doubt_setup = @ledger.doubt_setup

      def record(index, seconds, notes) = @ledger.add(@groups[index], @tests[index], seconds, notes)

      def lost(index) = @ledger.lost(@groups[index])

      # The unit failed, as this line says, and passed when it ran again, alone.
      def clashed(index, failure = '') = @ledger.clashed(@groups[index], failure)

      # Whether the next run will know what this one has found out.
      def remembers? = @log.kept? && !directory_to_keep

      # Where that is, if it is most likely thrown away: on CI, by a job that has not found the log of an earlier one.
      def directory_to_keep
        return unless @log.kept? && @first_run && !['', 'false'].include?(ENV.fetch('CI', ''))

        File.dirname(@log.path).delete_prefix("#{Dir.pwd}/")
      end

      def save = @ledger.save

      private

      # By what happened in earlier runs.
      def apart?(index) = @confirm && @entries[index]&.apart.to_i.positive?

      def names(indexes) = indexes.map { |index| @driver.id(@driver.units[index]) }.join(', ')

      def divisible = @divisible ||= @groups.each_index.reject { |index| apart?(index) }

      def estimate(index)
        @estimates.seconds(@groups[index], @tests[index]) { @driver.tests(@driver.units[index]) }
      end

      def sizes = @groups.zip(@tests).each_with_object(Hash.new(0)) { |(group, tests), sums| sums[group] += tests }

      def failed_before?(index)
        @entries[index]&.failed || @driver.failed_before?(@driver.units[index])
      end
    end
  end
end
