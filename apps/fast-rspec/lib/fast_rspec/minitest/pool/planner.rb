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
          Unit.new(id, Runner::Group.new(file_of(suite, suite.__filter(@options)), id), suite, names, false, true)
        end
      end

      # For one of several machines, one for each class of which it runs anything. From then on the class has
      # only those tests, whoever runs it.
      def units_of(partition, suites)
        chunks = ->(unit) { unit.names.sort.zip if divisible?(unit) && never_ordered?(unit.klass) }
        partition.select(whole_units(suites), chunks: chunks) { |unit| [unit.group, unit.names] }.map do |unit, names|
          next unit unless names

          unit.names &= names
          unit.klass.__part = names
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

      # Names key the runtime log and the reproduction command, so they must be unique and the
      # same next time: duplicates are numbered in load order, which no seed changes.
      def suite_ids
        seen = Hash.new(0)
        ::Minitest::Runnable.runnables.to_h do |suite|
          name = suite.name || anonymous(suite)
          count = seen[name] += 1
          [suite, count == 1 ? name : "#{name}~#{count}"]
        end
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

      # The class that `describe Invoice` makes is called Invoice, too, and is not.
      def file_of_constant(suite)
        Object.const_source_location(suite.name)&.first if suite.name && Object.const_get(suite.name).equal?(suite)
      rescue NameError
        nil
      end

      def relative(file) = file.delete_prefix("#{Dir.pwd}/")
    end
  end
end
