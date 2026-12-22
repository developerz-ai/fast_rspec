# frozen_string_literal: true

module FastRspec
  module Runner
    # Nothing else tells a test that hangs from a run that is slow, as results wait for those before
    # them. So a unit that takes long is mentioned at once, and later, once, where it is.
    class Lookout
      # Seconds after which there is something to say: that the unit is still running, and its
      # backtrace. The second in time for a CI job that may take ten minutes.
      AFTER = [60, 240].freeze

      # A backtrace in a log is taken for a failure otherwise.
      NO_FAILURE = 'This is no failure, the run goes on.'

      # What a backtrace has below the test: the framework, and below that the runner.
      OURS = File.expand_path('..', __dir__)
      RUNNER = "#{__dir__}/".freeze

      def initialize(driver, scheduler)
        @driver = driver
        @scheduler = scheduler
      end

      # How long the unit has to run for the next message, if `said` have been given. Not before it takes
      # twice as long as it did last time.
      def due(index, said)
        after = AFTER[said]
        after ? [after, 2 * @scheduler.seconds(index).to_f].max : Float::INFINITY
      end

      # `test` is the one that is running, if known.
      def mention(index, seconds, place, test = nil, stream = $stderr)
        place = "#{place}, now #{test}" if test
        Runner.interject("#{name(index)} has been running for #{seconds.round} s in #{place}. #{NO_FAILURE}", stream)
      end

      def trace(index, place, test, backtrace, stream = $stderr)
        lines = Array(backtrace).take_while { |line| !line.start_with?(RUNNER) }
        lines.pop while lines.last&.start_with?(OURS)
        place = "#{place}, now #{test}" if test
        title = "#{name(index)} is still running in #{place}. #{NO_FAILURE} It is at"
        Runner.interject([title, *lines].join("\n    "), stream)
      end

      private

      def name(index)
        unit = @driver.units[index]
        tests = @driver.weight(unit)
        tests > 1 ? "#{@driver.id(unit)} (#{tests} tests)" : @driver.id(unit)
      end
    end
  end
end
