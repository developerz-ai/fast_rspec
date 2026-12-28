# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Two runs of a unit, by the events of its Recorder: the first beside others and with a failure,
      # the second alone. An example has failed if it did so both times. One that passed at first may
      # fail now over what it has left behind itself, a file say.
      class Comparison
        # The message of an exception of these says it all.
        EXPECTATIONS = /\A(?:RSpec::Expectations|Minitest)::/

        # What failed: the exceptions by the example's position, and the errors outside of examples.
        def self.failures(events)
          events.each_with_object({}) do |(kind, detail, result), failures|
            case kind
            when :non_example_error then failures[detail] = nil
            when :example_finished
              error = Result.wrap(result).failure
              failures[detail] = error if error
            end
          end
        end

        # The results of the examples that have run, by their positions.
        def self.results(events)
          events.each_with_object({}) do |(kind, detail, result), results|
            case kind
            when :example_finished then results[detail] = result
            when :uneventful_passes
              detail.unpack('q*').each_slice(3) { |index, *times| results[index] = Result.uneventful(*times) }
            end
          end
        end

        # One of the two runs: its events, and by position what failed in it and the results of its examples.
        Attempt = Struct.new(:events, :failures, :results) do
          def self.of(events) = new(events, Comparison.failures(events), Comparison.results(events))

          def cleared?(index) = results.key?(index) && !failures.key?(index)
        end
        private_constant :Attempt

        def initialize(unit, first, second)
          @unit = unit
          @first = Attempt.of(first)
          @second = Attempt.of(second)
        end

        # What counts: the second run, without the failures that are new in it. One of these may have ended
        # it, by `--fail-fast` say, before it came to all that had failed. What it did not come to has not
        # passed, so then the first run counts, without the failures that the second has cleared.
        def events
          @events ||= came_to_all? ? combine(@second, @first) : combine(@first, @second)
        end

        def failed? = failures.any?

        # One line on the first failure that did not come back, if any.
        def cleared
          failure = @first.failures.keys.find { |key| !came_back?(key) }
          return unless failure

          failure.is_a?(Integer) ? describe(failure) : FastRspec::Runner::Aftermath.line(failure)
        end

        # Errors outside of examples have no position.
        def came_to_all?
          @first.failures.keys.grep(Integer).all? { |index| @second.results.key?(index) }
        end

        private

        # An error outside of examples is known by its text alone, which may name an object, a time or other callers
        # in each run. So as many of them as before are the same ones.
        def came_back?(key)
          return true if failures.key?(key)

          key.is_a?(String) && failures.keys.grep(String).size >= @first.failures.keys.grep(String).size
        end

        def describe(index)
          error = @first.failures[index]
          name = "#{error.class.name}: " unless EXPECTATIONS.match?(error.class.name)
          example = @unit.examples[index].full_description.strip
          pending = ' (pending when alone)' if Result.wrap(@second.results[index]).pending?
          FastRspec::Runner::Aftermath.named("#{example}#{pending}: #{name}", error.message)
        end

        def failures = @failures ||= Comparison.failures(events)

        def combine(run, other)
          run.events.map do |event|
            kind, index = event
            next event unless kind == :example_finished && run.failures.key?(index) && other.cleared?(index)

            [kind, index, other.results[index]]
          end
        end
      end
    end
  end
end
