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

      # In place of a part: what has failed, for `fast_rspec --failed`.
      FAILED = 'failed'
      autoload :Failures, 'fast_rspec/runner/failures'
      autoload :Names, 'fast_rspec/runner/names'

      # The work of this part may be so many times what was planned, and so many seconds more, before
      # it is worth a word. All other machines wait for the last.
      OUTDATED = 1.5
      NOTABLE = 30

      # A test class or top-level group that would be more work than all else a machine has to do is cut, if
      # it can be, into pieces of no more than this part of a machine's share. The others stay whole: what is
      # set up around a class is set up once for each piece.
      PIECE = 0.5

      # Precedes the directories of a suite in its log. The name of the plan is filed under it like a slow test.
      PLAN = 'plan for '

      # In a name: where an object is, which is somewhere else in every process.
      ADDRESS = /(?<=:)0x\h+/

      # What the plan has to know of a test class or top-level group, or a piece of one. `places` are those in the
      # run, of several if nothing tells which of them is which on another machine. `key` is the group as every
      # machine calls it.
      Item = Struct.new(:places, :group, :tests, :key, :cost, :piece) do
        # The tests, or some of them, as every machine calls them: a name may begin with the file.
        def common(some = tests)
          return some if key.file == group.file

          some.map { |test| test.start_with?(group.file) ? key.file + test.delete_prefix(group.file) : test }
        end

        # Whether these are names that every machine knows.
        def portable? = tests.all? { |test| Partition.portable(test) == test }

        def piece_with(names)
          known = common.zip(tests).to_h
          self.class.new(places, group, known.values_at(*names), key, nil, true)
        end
      end

      class << self
        # A name without what differs between machines or processes: objects have other addresses, and Buildkite has
        # the project in another directory on each machine.
        def portable(name)
          name.b.gsub(ADDRESS, '0x').gsub("#{Dir.pwd}/".b, '').force_encoding(name.encoding)
        end

        # The names of the plans, if some of these logs go by different ones.
        def different_plans(logs)
          plans = Hash.new { |all, group| all[group] = [] }
          logs.each do |log|
            log.to_h.each { |group, entry| plans[group] |= entry.slow.keys if group.name.start_with?(PLAN) }
          end
          plans.each_value.find { |names| names.size > 1 }
        end

        # A file as seen from the project. In bytes, as the project may be in a directory that the locale has no
        # characters for.
        def relative(file)
          root = Dir.pwd.b
          path = file.b.delete_prefix("#{root}/")
          if File.absolute_path?(path)
            require 'pathname'
            path = Pathname.new(path).relative_path_from(root).to_s
          end
          path.force_encoding(file.encoding)
        rescue ArgumentError # on another drive
          file
        end

        # The part that this run is, if any.
        attr_reader :taken

        # Something else that selects from the suite, for the run that this process is about to start.
        attr_writer :stand_in

        # What the environment asks for, or nil.
        def take
          value = Runner.take_variable(VARIABLE)
          return @taken = @stand_in if @stand_in
          return if value.to_s.empty?
          return @taken = Failures.new if value == FAILED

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

      # The log in which the run leaves what it has measured, and the name of its file.
      def log(root) = RuntimeLog.of_part(self, root)
      def log_name = "partition-#{@number}-of-#{@count}.log"

      # Whether what this part has of some class or group is not all of it.
      def divided? = @mine.any?(&:piece)

      # The items of this part, each with the names of its tests that belong to it, or nil if it is not
      # divided. The block returns an item's Group and the names of its tests. `chunks` is asked for those of a
      # long one, in an order that is the same everywhere, by what has to stay together. `look` returns the same
      # for items of which nothing tells which is which on another machine, and nil for all others. `titles` is
      # for a frontend whose names are places in a file: what an item, or a list of its tests, is called.
      def select(items, log = RuntimeLog.shared, chunks: ->(_) {}, look: ->(_) {}, titles: ->(_, _) {}, &)
        whole = plan(together(items, look, &), log)
        @files = whole.map { |item| item.group.file }.uniq
        all = cut_long(whole) { |item| chunks.call(items[item.places.first]) if item.places.one? }
        parts = divide(all)
        @mine = parts[@number - 1]
        @plan = digest(parts) { |place, tests| titles.call(items[place], tests) }
        Runner.say "partition #{@name}: #{share(all)} (plan #{@plan}, the same for every partition)"
        mine(items)
      end

      # Says so if this part has turned out much more work than the timings had it. By how much this
      # machine is faster or slower than theirs does not matter: the others are, too.
      def review(log)
        @measured = true
        leave_plan_in(log)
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

      # Whoever puts together the logs of all parts can tell by that whether they had the same one. It is filed under
      # the directory that all files are in, `spec` say, as a project may divide several suites, or parts of one.
      def leave_plan_in(log)
        return if @files.empty?

        first, last = @files.map { |file| Partition.relative(file).delete_prefix('./').split('/')[..-2] }.minmax
        common = first.zip(last).take_while { |one, other| one == other }.map(&:first)
        group = Group.new(Ledger::SETUP.file, "#{PLAN}#{common.join('/')}, parts: #{@count}")
        log.replace(group, RuntimeLog::Entry.new(0.0, 1, false, { @plan => 0.0 }))
        log.save
      end

      def mine(items)
        pieces = @mine.group_by(&:places).flat_map do |places, mine|
          places.map { |place| [place, (mine.flat_map(&:tests) if mine.first.piece)] }
        end
        pieces.sort_by(&:first).map { |place, tests| [items[place], tests] }
      end

      # One for each of the items, or for all of those that look the same.
      def together(items, look)
        items.each_index.group_by { |place| look.call(items[place]) || place }.each_value.map do |places|
          groups, tests = places.map { |place| yield(items[place]) }.transpose
          group = groups.min_by(&:to_a)
          Item.new(places, group, tests.flatten(1), Group.new(Partition.relative(group.file), group.name))
        end
      end

      # In one order everywhere, whatever the seed: sums of the same numbers can differ in the last digit
      # if they are added up in another, and then so could the plan.
      def plan(all, log)
        all = all.sort_by { |item| item.key.to_a }
        @estimates = Estimates.new(log)
        @timings = log.name if all.any? { |item| @estimates.known?(item.key) }
        # A Minitest class that runs itself in its own way may have no tests we know of.
        all.each { |item| item.cost = cost(item, [item.tests.size, 1].max) }
      end

      def cost(item, count = item.tests.size)
        @estimates.seconds(item.key, count) { item.common.map { |test| Partition.portable(test) }.sort }
      end

      def cut_long(all)
        fair = all.sum(&:cost) / @count
        all.flat_map { |item| item.cost > fair ? cut(item, yield(item), fair) : [item] }
      end

      # Tests that have another name on another machine cannot be dealt out.
      def cut(item, chunks, fair)
        return [item] if chunks.nil? || chunks.size < 2 || !item.portable?

        chunks = chunks.map { |chunk| item.common(chunk) }
        @estimates.pieces(item.key, chunks, fair * PIECE).map do |names|
          item.piece_with(names).tap { |piece| piece.cost = cost(piece) }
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

      # Two machines that go by different plans have to see it here. So there is all in it that can differ and that
      # nothing above makes up for: a file that only one of them has, or a loop over a directory, which other file
      # systems list in another order.
      def digest(parts)
        require 'zlib'
        names = parts.each_with_index.flat_map do |part, number|
          part.flat_map do |item|
            titles = yield(item.places.first, (item.tests if item.piece))
            [number, *item.key, item.tests.size, *(item.common if item.piece), *titles]
          end
        end
        Zlib.crc32(names.map { |name| Partition.portable(name.to_s).b }.join("\0")).to_s(16)
      end
    end
  end
end
