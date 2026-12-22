# frozen_string_literal: true

module FastRspec
  module Runner
    # What the first test of a process takes longer than others, as it finds nothing loaded. A run in one process
    # pays for that as well, but once. Booked as the test's own time it would make a handful of tests look worth
    # several workers, each of which then has to pay.
    class WarmUp
      # The first test of a process, its seconds, and the number and the seconds of all tests in the same unit.
      Opening = Struct.new(:test, :own, :tests, :seconds) do
        # In the order in which they ran.
        def add(name, took)
          self.test, self.own = name, took if tests.zero? # rubocop:disable Style/ParallelAssignment -- a pair
          self.tests += 1
          self.seconds += took
        end

        def correct(factor)
          self.own *= factor
          self.seconds *= factor
        end

        # What the others of the unit took on average, or nil if there are none.
        def usual = ((seconds - own) / (tests - 1) if tests > 1)
      end

      # Seconds, or nil if this run tells nothing about it.
      attr_reader :seconds

      # `before` is what earlier runs took it for.
      def initialize(before)
        @before = before
        @openings = []
      end

      def add(entry, opening)
        @openings << [entry, opening] if opening&.tests&.positive?
      end

      # Takes it off the entries of the units that came first. `entries` are those of all units.
      def deduct(entries)
        usual = usual_of(entries)
        extras = @openings.filter_map do |entry, opening|
          others = opening.usual || usual
          [entry, opening.test, [opening.own - others, 0.0].max] if others
        end
        return if extras.empty?

        typical = typical(extras.map(&:last))
        extras.each { |entry, test, extra| shorten(entry, test, [extra, typical].min) }
      end

      private

      # What a test takes that is not the first one, on average, or nil if there is no other.
      def usual_of(entries)
        tests = entries.sum(&:tests) - @openings.size
        [(entries.sum(&:seconds) - @openings.sum { |_entry, opening| opening.own }) / tests, 0.0].max if tests.positive?
      end

      # One first test may be slow by itself, but hardly half of them. A single one proves nothing, so then it is no
      # more than what was typical before.
      def typical(extras)
        return [extras.first, @before || 0.0].min if extras.one?

        @seconds = extras.sort[(extras.size - 1) / 2]
      end

      def shorten(entry, test, seconds)
        entry.seconds = [entry.seconds - seconds, 0.0].max
        entry.slow[test] = [entry.slow[test] - seconds, 0.0].max if entry.slow.key?(test)
      end
    end
  end
end
