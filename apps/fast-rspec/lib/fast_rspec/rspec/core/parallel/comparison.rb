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

        def initialize(unit, first, second)
          @unit = unit
          @before = Comparison.failures(first)
          @after = Comparison.failures(second)
          @first = first
          @second = second
        end

        # The second run, without the failures that are new in it.
        def events
          @second.map do |event|
            kind, index = event
            kind == :example_finished && overruled?(index) ? [kind, index, earlier_results.fetch(index)] : event
          end
        end

        def failed? = @after.keys.any? { |failure| !overruled?(failure) }

        # One line on the first failure that did not come back, if any.
        def cleared
          failure = @before.keys.find { |key| !@after.key?(key) }
          return unless failure
          return FastRspec::Runner::Aftermath.line(failure) unless failure.is_a?(Integer)

          error = @before[failure]
          name = "#{error.class.name}: " unless EXPECTATIONS.match?(error.class.name)
          example = @unit.examples[failure].full_description.strip
          pending = ' (pending when alone)' if pending_now?(failure)
          FastRspec::Runner::Aftermath.named("#{example}#{pending}: #{name}", error.message)
        end

        private

        def pending_now?(index)
          @second.any? do |kind, detail, result|
            kind == :example_finished && detail == index && Result.wrap(result).pending?
          end
        end

        def overruled?(failure) = @after.key?(failure) && !@before.key?(failure) && earlier_results.key?(failure)

        def earlier_results
          @earlier_results ||= @first.each_with_object({}) do |(kind, detail, result), results|
            case kind
            when :example_finished then results[detail] = result
            when :uneventful_passes
              detail.unpack('q*').each_slice(3) { |index, *times| results[index] = Result.uneventful(*times) }
            end
          end
        end
      end
    end
  end
end
