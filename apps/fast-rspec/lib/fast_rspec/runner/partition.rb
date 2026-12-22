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

      # A test class or top-level group that would be more work than all else a machine has to do is cut, if
      # it can be, into pieces of no more than this part of a machine's share. The others stay whole: what is
      # set up around a class is set up once for each piece.
      PIECE = 0.5

      # Such a name of a test is another one in every process.
      ADDRESS = /0x\h{6}/

      # What the plan has to know of a test class or top-level group, or a piece of one. `index` is its place
      # in the run.
      Item = Struct.new(:index, :group, :tests, :cost, :piece)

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

      attr_reader :name

      # Those of the whole suite.
      attr_reader :files

      # Whether the log knows by now how long the groups have taken.
      def measured? = @measured ? true : false

      # Of the file in which the run leaves what it has measured.
      def log_name = "partition-#{@number}-of-#{@count}.log"

      # Whether what this part has of some class or group is not all of it.
      def divided? = @mine.any?(&:piece)

      # The items of this part, each with the names of its tests that belong to it, or nil if it is not
      # divided. The block returns an item's Group and the names of its tests. `chunks` is asked for those of a
      # long one, in an order that is the same everywhere, by what has to stay together.
      def select(items, log = RuntimeLog.shared, chunks: ->(_item) {}, &)
        whole = plan(items, log, &)
        @files = whole.map { |item| item.group.file }.uniq
        all = cut_long(whole) { |item| chunks.call(items[item.index]) }
        parts = divide(all)
        @mine = parts[@number - 1]
        Runner.say "partition #{@name}: #{share(all)} (plan #{digest(parts)}, the same for every partition)"
        @mine.group_by(&:index).sort.map { |index, mine| [items[index], (mine.flat_map(&:tests) if mine.first.piece)] }
      end

      # Says so if this part has turned out much more work than the timings had it. By how much this
      # machine is faster or slower than theirs does not matter: the others are, too.
      def review(log)
        @measured = true
        return unless @timings

        pairs = @mine.group_by(&:group).filter_map do |group, items|
          [items.sum(&:cost), log.own(group).seconds] if log.own(group)
        end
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
        @estimates = Estimates.new(log)
        @timings = log.name if all.any? { |item| @estimates.known?(item.group) }
        # A Minitest class that runs itself in its own way may have no tests we know of.
        all.each { |item| item.cost = @estimates.seconds(item.group, [item.tests.size, 1].max) { item.tests.sort } }
      end

      def cut_long(all)
        fair = all.sum(&:cost) / @count
        all.flat_map { |item| item.cost > fair ? cut(item, yield(item), fair) : [item] }
      end

      def cut(item, chunks, fair)
        return [item] if chunks.nil? || chunks.size < 2 || item.tests.grep(ADDRESS).any?

        @estimates.pieces(item.group, chunks, fair * PIECE).map do |tests|
          Item.new(item.index, item.group, tests, @estimates.seconds(item.group, tests.size) { tests }, true)
        end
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
        Zlib.crc32(parts.map { |part| part.map { |item| [*item.group, *(item.tests if item.piece)] } }.inspect).to_s(16)
      end
    end
  end
end
