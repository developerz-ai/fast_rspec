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

      # Follows the class in the name of a slice: its positions in the order the seed gives.
      SLICE = /\[(\d+)-(\d+)\]\z/

      def initialize(options)
        @options = options
      end

      def units(suites, workers, log)
        wholes = whole_units(suites)
        @estimates = Runner::Estimates.new(log, wholes.map(&:group))
        fair_share = wholes.sum { |unit| cost(unit) } / workers.to_f
        wholes.flat_map { |unit| cut(unit, workers, fair_share) }
      end

      # One for each class.
      def whole_units(suites)
        ids = suite_ids
        suites.filter_map do |suite|
          names = suite.filter_runnable_methods(@options)
          # A class that runs itself its own way may have work we cannot see.
          next if names.empty? && !runs_itself?(suite)

          id = ids.fetch(suite) { suite.to_s }
          Unit.new(id, Runner::Group.new(file_of(suite, names), id), suite, names, false, true)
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
        blindly = MinitestPool.split_classes && workers > 1 && !@estimates.known?(unit.group)
        # A little more than its share is still a fair one, and may be a rounding error.
        return unit unless (blindly || cost(unit) > fair_share * 1.01) && divisible?(unit)

        blindly ? even_slices(unit, workers) : slices(unit, fair_share / 2)
      end

      def even_slices(unit, count)
        size = unit.names.size
        (0...size).each_slice((size / count.to_f).ceil).map { |part| slice_of(unit, part.first..part.last) }
      end

      def slices(unit, limit) = @estimates.cut(unit.group, unit.names, limit).map { |range| slice_of(unit, range) }

      def slice_of(unit, range)
        Unit.new("#{unit.id}[#{range.first + 1}-#{range.last + 1}]", unit.group, unit.klass, unit.names[range], true,
                 range.first.zero?)
      end

      # Tests that depend on each other, or on something set up around the class, stay together.
      def divisible?(unit)
        suite = unit.klass
        size = unit.names.size
        return false if size < 2 || MinitestPool.whole_classes || runs_itself?(suite)
        return false unless %i[random parallel].include?(suite.run_order)

        size >= MANY || suite <= ::Minitest::Parallel::Test || MinitestPool.split_classes
      end

      def runs_itself?(suite)
        plain = [::Minitest::Runnable.singleton_class, *MinitestPool.transparent]
        %i[run run_suite with_info_handler].any? { |name| !plain.include?(suite.method(name).owner) }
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

      # Where its first test is defined. Once that file is gone, so is what the log has on the class.
      def file_of(suite, names)
        name = names.min
        file, = suite.instance_method(name).source_location if name && suite.method_defined?(name)
        relative(file || $PROGRAM_NAME)
      end

      def relative(file) = file.delete_prefix("#{Dir.pwd}/")
    end
  end
end
