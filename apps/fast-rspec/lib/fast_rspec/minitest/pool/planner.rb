# frozen_string_literal: true

require_relative 'settings'

module FastRspec
  module MinitestPool
    # Some or all tests of one class. `names` is what the parent expects to be run; `part` says
    # whether that is only a slice, which the worker then has to ask for.
    Unit = Struct.new(:id, :group, :klass, :names, :part, :leading) do
      def run(reporter, options, only: (names if part))
        options = options.merge(only_methods: only) if only
        klass.run_suite(reporter, options)
      end
    end

    # Cuts the suites into units: a class each, except that a class that takes longer than a
    # worker's fair share is sliced, or the run would last as long as that class does.
    class Planner
      # Tests of one class tend to share a scratch file or a port. Unless `parallelize_me!` says
      # they don't, slicing has to be worth the risk. Rails' default threshold, for its own.
      MANY = 50

      # Where single tests may go anywhere, no slice is a larger part of a worker's fair share than this. So
      # the workers end at about the same time, and there are never more than a few dozen messages more.
      FINE = 1 / 8r

      # Follows the class in the name of a slice: its positions in the order the seed gives.
      SLICE = /\[(\d+)-(\d+)\]\z/

      TEST_FILE = %r{(?:\A|/)test_[^/]*\.rb\z|_(?:test|spec)\.rb\z}

      # What Ruby calls a class, whatever that says itself.
      RUBY_NAME = Module.instance_method(:name)

      def initialize(options)
        @options = options
      end

      def units(suites, workers, log)
        wholes = whole_units(suites)
        @estimates = Runner::Estimates.new(log)
        fair_share = wholes.sum { |unit| cost(unit) } / workers.to_f
        wholes.flat_map { |unit| cut(unit, workers, fair_share) }
      end

      # One for each class.
      def whole_units(suites)
        ids = suite_ids
        suites.filter_map do |suite|
          names = suite.filter_runnable_methods(@options)
          next if names.empty? && !MinitestPool.runs_itself?(suite)

          id = ids.fetch(suite) { suite.to_s }
          # What the class is filed under does not depend on which of its tests this machine has.
          all = @options[:__parts] ? suite.filter_runnable_methods(@options.except(:__parts)) : names
          Unit.new(id, Runner::Group.new(file_of(suite, all), id), suite, names, false, true)
        end
      end

      # For one of several machines, one for each class of which it runs anything.
      def units_of(partition, suites)
        chunks = ->(unit) { unit.names.sort.zip if divisible?(unit) && never_ordered?(unit.klass) }
        units = whole_units(suites)
        mine = partition.select(units, chunks: chunks, look: look_in(units)) do |unit|
          [Runner::Group.new(home_of(unit.klass, unit.names), unit.id), unit.names]
        end
        mine.map do |unit, names|
          unit.names &= names if (unit.part = !names.nil?)
          unit
        end
      end

      # The units with these ids, which `units` made in another run with the same seed.
      def named(ids, suites)
        by_id = whole_units(suites).to_h { |unit| [unit.id, unit] }
        ids.map do |id|
          next by_id[id] if by_id.key?(id)

          slice = id.match(SLICE)
          whole = by_id[slice.pre_match] if slice
          raise Error, "nothing here is called #{id}; run the command as it was printed" unless whole

          slice_of(whole, (slice[1].to_i - 1)..(slice[2].to_i - 1))
        end
      end

      private

      def cost(unit) = @estimates.seconds(unit.group, [unit.names.size, 1].max) { unit.names }

      # Where the suite is used to it, a class of which the log knows nothing is cut before it can
      # turn out as the one that holds up the run: a slice for each worker at most, as each slice is a
      # message.
      def cut(unit, workers, fair_share)
        return unit if workers < 2 || !divisible?(unit)

        single = MinitestPool.single_tests?(unit.klass)
        return even_slices(unit, workers) if single && !@estimates.known?(unit.group)
        return slices(unit, fair_share * FINE) if single

        # A little more than its share is still a fair one, and may be a rounding error.
        cost(unit) > fair_share * 1.01 ? slices(unit, fair_share / 2) : unit
      end

      def even_slices(unit, count)
        size = unit.names.size
        (0...size).each_slice((size / count.to_f).ceil).map { |part| slice_of(unit, part.first..part.last) }
      end

      def slices(unit, limit)
        ranges = @estimates.cut(unit.group, unit.names, limit)
        ranges.one? ? unit : ranges.map { |range| slice_of(unit, range) }
      end

      def slice_of(unit, range)
        Unit.new("#{unit.id}[#{range.first + 1}-#{range.last + 1}]", unit.group, unit.klass, unit.names[range], true,
                 range.first.zero?)
      end

      # `parallelize_me!` takes back the fixed order of a superclass, but not on a single core. All machines that
      # divide the suite have to come to the same answer.
      def never_ordered?(suite)
        suite.ancestors.grep(Class).take_while { |klass| klass <= ::Minitest::Runnable }.all? { |klass| any_order?(klass) }
      end

      def any_order?(suite) = %i[random parallel].include?(suite.run_order)

      # Tests that depend on each other, or on something set up around the class, stay together. Not by
      # anything that depends on the number of cores, for the same reason.
      def divisible?(unit)
        suite = unit.klass
        size = unit.names.size
        return false if size < 2 || MinitestPool.whole_classes || MinitestPool.runs_itself?(suite)
        return false unless any_order?(suite)

        size >= MANY || MinitestPool.split_classes || suite <= ::Minitest::Parallel::Test ||
          (suite <= ::Minitest::Test && suite.__independent?)
      end

      # Names key the runtime log and the reproduction command, so they must be unique and the same next time, and on
      # every machine that divides the suite. Minitest::TestTask loads the files in another order each time, so those
      # that share a name are numbered by where they are, and only those that look the same in the order of loading.
      def suite_ids
        ids = {}
        ::Minitest::Runnable.runnables.group_by { |suite| name_of(suite) }.each do |name, suites|
          suites = suites.sort_by.with_index { |suite, place| [*look_of(suite), place] } if suites.size > 1
          suites.each_with_index { |suite, index| ids[suite] = index.zero? ? name : "#{name}~#{index + 1}" }
        end
        ids
      end

      # `describe Policy.new(1)` makes a class that is called after an object.
      def name_of(suite) = Runner::Partition.portable(suite.name || anonymous(suite))

      # The file, and the tests with their places.
      def look_of(suite)
        tests = suite.methods_matching(/^test_/).sort.map do |test|
          [test, *suite.instance_method(test).source_location].map { |detail| detail.to_s.b }.join(':')
        end
        [home_of(suite, suite.methods_matching(/^test_/)), Runner::Partition.portable(tests.join("\n"))]
      end

      # Which of two that look the same is the first depends on the order of loading. So they stay on one machine.
      def look_in(units)
        names = units.map { |unit| name_of(unit.klass) }.tally
        ->(unit) { [name_of(unit.klass), *look_of(unit.klass)] if names.fetch(name_of(unit.klass)) > 1 }
      end

      # The file that the class is filed under, but for one that two files have tests for, as both may say
      # `class OrderTest`. Which of them has made it depends on the order of loading, too.
      def home_of(suite, names)
        file = file_of(suite, names)
        files = suite.public_instance_methods(false).grep(/^test_/).filter_map do |test|
          suite.instance_method(test).source_location&.first
        end
        files = files.uniq.map { |one| relative(one) }.grep(TEST_FILE)
        files.include?(file) ? files.min : file
      end

      def anonymous(suite)
        test = suite.public_instance_methods(false).grep(/^test_/).min
        file, line = suite.instance_method(test).source_location if test
        file ? "#{relative(file)}:#{line}" : 'anonymous'
      end

      # The file of the class rather than of its tests, which a module or a gem like shoulda may have
      # defined. Once that file is gone, so is what the log has on the class.
      def file_of(suite, names)
        name = names.min
        file = file_of_constant(suite)
        file ||= suite.instance_method(name).source_location&.first if name && suite.method_defined?(name)
        relative(file || $PROGRAM_NAME)
      end

      # The class that `describe Invoice` makes says that it is called Invoice, too. Such a name may be any text, and
      # to look it up may load code of the app. Here nothing is loaded that is not there yet.
      def file_of_constant(suite)
        *outer, own = RUBY_NAME.bind_call(suite).to_s.split('::')
        scope = outer.reduce(Object) { |mod, name| loaded_constant(mod, name) }
        scope.const_source_location(own, false).first if own && suite.equal?(loaded_constant(scope, own))
      rescue NameError # `#<Class:0x000078e1c8b3f0a8>::Inner` is no constant
        nil
      end

      # nil if there is none, or none yet.
      def loaded_constant(scope, name)
        return unless Module === scope && scope.const_defined?(name, false) && !scope.autoload?(name, false)

        scope.const_get(name, false)
      end

      def relative(file) = Runner::Partition.relative(file)
    end
  end
end
