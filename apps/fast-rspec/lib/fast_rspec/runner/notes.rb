# frozen_string_literal: true

module FastRspec
  module Runner
    # What a driver has to say about a unit it ran that helps to plan the next run.
    class Notes
      # Seconds below which nobody needs to know what a single test took.
      SLOW = 0.02

      # Seconds by the test's name.
      attr_reader :slow

      def initialize
        @slow = {}
        @failed = @cut_short = false
      end

      def took(name, seconds)
        @slow[name] = seconds if seconds >= SLOW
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
