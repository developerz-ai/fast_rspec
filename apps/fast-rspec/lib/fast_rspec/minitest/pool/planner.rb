# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Some or all tests of one class. `names` is what the parent expects to be run; `part` says
    # whether that is only a slice, which the worker then has to ask for.
    Unit = Struct.new(:id, :klass, :names, :part, :leading) do
      def run(reporter, options, only: (names if part))
        options = options.merge(only_methods: only) if only
        klass.run_suite(reporter, options)
      end
    end

    # Cuts the suites into units: a class each, except that a class with more tests than a
    # worker's fair share is sliced, or the run would last as long as that class does.
    class Planner
      # Tests of one class tend to share a scratch file or a port. Unless `parallelize_me!` says
      # they don't, slicing has to be worth the risk. Rails' default threshold, for its own.
      MANY = 50

      def initialize(options, workers)
        @options = options
        @workers = workers
      end

      def units(suites)
        ids = suite_ids
        tests = suites.to_h { |suite| [suite, suite.filter_runnable_methods(@options)] }
        fair_share = tests.sum { |_suite, names| names.size }.fdiv(@workers)

        suites.flat_map do |suite|
          names = tests.fetch(suite)
          # A class that runs itself its own way may have work we cannot see.
          next [] if names.empty? && !runs_itself?(suite)

          slices(suite, names, ids.fetch(suite) { suite.to_s }, fair_share)
        end
      end

      private

      def slices(suite, names, id, fair_share)
        return [Unit.new(id, suite, names, false, true)] if names.size <= fair_share || whole?(suite, names.size)

        parts = names.each_slice((fair_share / 2).ceil).to_a
        parts.map.with_index(1) do |part, number|
          Unit.new("#{id}[#{number}/#{parts.size}]", suite, part, true, number == 1)
        end
      end

      # Tests that depend on each other, or on something set up around the class, stay together.
      def whole?(suite, size)
        return true if size < 2 || MinitestPool.whole_classes || runs_itself?(suite)
        return true unless %i[random parallel].include?(suite.run_order)

        size < MANY && !(suite <= ::Minitest::Parallel::Test)
      end

      def runs_itself?(suite)
        %i[run run_suite with_info_handler].any? do |name|
          suite.method(name).owner != ::Minitest::Runnable.singleton_class
        end
      end

      # Names key the runtime log and the reproduction command, so they must be unique and the
      # same next time: duplicates are numbered in load order, which no seed changes.
      def suite_ids
        seen = Hash.new(0)
        ::Minitest::Runnable.runnables.to_h do |suite|
          name = suite.name || anonymous(suite)
          name = "#{name}~filtered" if filtered?
          count = seen[name] += 1
          [suite, count == 1 ? name : "#{name}~#{count}"]
        end
      end

      # A filtered class takes a different time; it must not overwrite what the log knows.
      def filtered? = @options.values_at(:include, :filter, :exclude).any?

      def anonymous(suite)
        test = suite.public_instance_methods(false).grep(/^test_/).min
        file, line = suite.instance_method(test).source_location if test
        file ? "#{file.delete_prefix("#{Dir.pwd}/")}:#{line}" : 'anonymous'
      end
    end
  end
end
