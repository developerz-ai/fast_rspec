# frozen_string_literal: true

module FastRspec
  module Runner
    # What a driver has to say about a unit it ran that helps to plan the next run.
    class Notes
      # Seconds below which nobody needs to know what a single test took.
      SLOW = 0.02

      # Seconds by the test's name.
      attr_reader :slow

      # The WarmUp::Opening if this is the first unit of its process.
      attr_reader :opening

      def initialize(first: false)
        @opening = WarmUp::Opening.new(nil, 0.0, 0, 0.0) if first
        @slow = {}
        @seconds = 0.0
        @failed = @cut_short = false
      end

      # In the order in which the tests ran.
      def took(name, seconds)
        @seconds += seconds
        @slow[name] = seconds if seconds >= SLOW
        @opening&.add(name, seconds)
      end

      # The unit took less than the clocks of its tests say, as those run on while the machine is busy with
      # something else.
      def correct(seconds)
        return if seconds >= @seconds

        @slow.transform_values! { |own| own * seconds / @seconds }
        @opening&.correct(seconds / @seconds)
        @seconds = seconds
      end

      attr_writer :failed

      def failed! = @failed = true
      def failed? = @failed

      # Not all of its tests were run.
      def cut_short! = @cut_short = true
      def cut_short? = @cut_short
    end
  end
end
