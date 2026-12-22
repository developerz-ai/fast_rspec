# frozen_string_literal: true

module FastRspec
  module Runner
    # One machine's part of a suite that several machines run together, as in `2/5`. They cannot
    # talk to each other, so each works out all parts and takes its own. What goes into that must be
    # the same everywhere: neither the seed nor the number of cores, and the same timings.
    class Partition
      VARIABLE = 'FAST_RSPEC_PARTITION'
      PATTERN = %r{\A([1-9]\d*)/([1-9]\d*)\z}
      AUTO = 'auto'

      # The work of this part may be so many times what was planned, and so many seconds more, before
      # it is worth a word. All other machines wait for the last.
      OUTDATED = 1.5
      NOTABLE = 30

      # What the plan has to know of a test class or top-level group. `index` is its place in the run.
      Item = Struct.new(:index, :group, :tests, :cost)

      class << self
        # The part that this run is, if any.
        attr_reader :taken

        # What the environment asks for, or nil. Only this run is meant, and nothing its tests start.
        def take
          value = ENV.delete(VARIABLE)
          return if value.to_s.empty?

          name = resolve(value) { |problem| abort "fast_rspec: #{VARIABLE}: #{problem}" }
          @taken = new(name)
        end

        # The part by its name. Yields what is wrong with the value if it names none.
        def resolve(value)
          name = value == AUTO ? ParallelJob.part : value
          return yield(ParallelJob.help) unless name
          return name if part?(name)

          yield "#{name.inspect} is no part such as 2/5"
        end

        private

        def part?(name)
          number, count = name.match(PATTERN)&.captures&.map(&:to_i)
          !number.nil? && number <= count
        end
      end

      def initialize(name)
        @name = name
        @number, @count = name.split('/').map(&:to_i)
      end

      # Those of the whole suite.
      attr_reader :files

      # Whether the log knows by now how long the groups have taken.
      def measured? = @measured ? true : false

      # Of the file in which the run leaves what it has measured.
      def log_name = "partition-#{@number}-of-#{@count}.log"

      # The items of this part. The block returns an item's Group and the names of its tests.
      def select(items, log = RuntimeLog.shared, &)
        all = plan(items, log, &)
        @files = all.map { |item| item.group.file }.uniq
        parts = divide(all)
        @mine = parts[@number - 1]
        Runner.say "partition #{@name}: #{share(all)} (plan #{digest(parts)}, the same for every partition)"
        items.values_at(*@mine.map(&:index).sort)
      end

      # Says so if this part has turned out much more work than the timings had it. By how much this
      # machine is faster or slower than theirs does not matter: the others are, too.
      def review(log)
        @measured = true
        return unless @timings

        pairs = @mine.filter_map { |item| [item.cost, log[item.group].seconds] if log[item.group] }
        planned = pairs.sum(&:first) * Timings.pace(pairs)
        taken = pairs.sum(&:last)
        return if taken < planned * OUTDATED || taken < planned + NOTABLE

        Runner.say "this part was #{taken.round} s of work, and only #{planned.round} s going by #{@timings}. " \
                   "Bring that up to date with `fast_rspec timings`: #{Timings::GUIDE}"
      end

      private

      # In one order everywhere, whatever the seed: sums of the same numbers can differ in the last digit
      # if they are added up in another, and then so could the plan.
      def plan(items, log)
        all = items.each_with_index.map { |item, index| Item.new(index, *yield(item)) }
                   .sort_by { |item| item.group.to_a }
        estimates = Estimates.new(log)
        @timings = log.name if all.any? { |item| estimates.known?(item.group) }
        # A Minitest class that runs itself in its own way may have no tests we know of.
        all.each { |item| item.cost = estimates.seconds(item.group, [item.tests.size, 1].max) { item.tests.sort } }
      end

      # Longest first, each to the part that has the least so far.
      def divide(all)
        totals = Array.new(@count) { |number| [0.0, number] }
        parts = Array.new(@count) { [] }
        all.sort_by.with_index { |item, place| [-item.cost, place] }.each do |item|
          least = totals.min
          least[0] += item.cost
          parts[least[1]] << item
        end
        parts
      end

      def share(all)
        tests = "#{count(@mine)} of #{count(all)} tests"
        return "#{tests}, divided by their number, as there are no timings" unless @timings

        format('%<tests>s, %<mine>.1f of %<all>.1f s by %<timings>s',
               tests: tests, mine: @mine.sum(&:cost), all: all.sum(&:cost), timings: @timings)
      end

      def count(items) = items.sum { |item| item.tests.size }

      def digest(parts)
        require 'zlib'
        Zlib.crc32(parts.map { |part| part.map { |item| item.group.to_a } }.inspect).to_s(16)
      end
    end
  end
end
