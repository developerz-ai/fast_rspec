# frozen_string_literal: true

module FastRspec
  module Runner
    # How many workers a run is worth. Each one costs a fork, whatever it sets up for itself and
    # its copies of the memory it writes to; and the parent takes in one result after the other. So
    # a cheap suite gets few or none, and only one that has something to divide gets them all.
    class Staffing
      # Seconds of work below which another worker costs more than it saves.
      WORTH_A_WORKER = 0.05

      # Seconds that several workers have to save for any to be started. Less is hardly noticed, and
      # on a busy machine not saved at all, while the CPU time doubles for cheap tests.
      WORTH_DIVIDING = 0.25

      # Seconds it costs the parent and the worker to pass on the result of one test.
      REPORTING = 0.000_03

      # Seconds that a test has to take on average for a suite to be divided. By the numbers above a little more
      # than twice the REPORTING would do. But what the log has on so short a test may come from a run with several
      # workers, where it took up to twice as long as alone: each copies the memory it writes to, and they share
      # caches. Going by that, a suite would be divided again and again that takes longer so.
      WORTH_REPORTING = 4 * REPORTING

      # Seconds after which a unit that still runs, or a worker that still boots, says something
      # about how long things take here.
      PATIENCE = 0.03

      # `in_any_case` is the number of those that start whether there is a unit for them or not.
      attr_reader :limit, :in_any_case

      # With `all` the number is not up for discussion: the user has asked for it. With `every`
      # there may even be fewer units than workers.
      def initialize(limit, all: false, every: false)
        @limit = limit
        @all = all
        @in_any_case = every ? limit : 0
        @seconds = 0.0
        @tests = 0
      end

      # A unit that has not been measured before took this long.
      def learn(seconds, tests)
        @seconds += seconds
        @tests += tests
      end

      # For that many seconds of work in that many tests.
      def wanted(seconds, tests)
        return @limit if @all
        return 1 if tests.zero?

        [seconds / WORTH_A_WORKER, seconds / tests / REPORTING, @limit].min.floor.clamp(1, @limit)
      end

      # Whether that much work is better divided than done right here. `setup` is how long it takes
      # until the workers can begin. Where that is long, each worker also warms up a large app, and what they
      # save should be more than what they cost.
      def worth_dividing?(seconds, tests, setup = 0)
        return false if seconds < tests * WORTH_REPORTING

        divided = setup + (seconds / wanted(seconds, tests)) + (tests * REPORTING)
        seconds - divided > [WORTH_DIVIDING, setup].max
      end

      # Seconds per test in this run so far; 0 if it is too early to tell. `running` has, for each
      # worker, the time since it was given its unit, and the number of tests in it: 0 if it still
      # boots. One that takes long to boot has connected to something, and its tests will use it.
      def pace(running)
        late = running.select { |seconds, _tests| seconds > PATIENCE }
        seconds = @seconds + late.sum(&:first)
        tests = @tests + late.sum(&:last)
        return 0 if seconds.zero?

        tests.zero? ? Float::INFINITY : seconds / tests
      end
    end
  end
end
