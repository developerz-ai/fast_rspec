# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # `change { x }`; each of `by`, `from` and `to` continues with a more specific matcher.
      class Change < BaseMatcher
        include BlockExpectation

        def initialize(receiver = nil, message = nil, &block)
          super()
          @receiver = receiver
          @message = message
          @block = block
        end

        def by(expected_delta)
          relatively(expected_delta, :by) { |delta| values_match?(expected_delta, delta) }
        end

        def by_at_least(minimum)
          relatively(minimum, :by_at_least) { |delta| delta >= minimum }
        end

        def by_at_most(maximum)
          relatively(maximum, :by_at_most) { |delta| delta <= maximum }
        end

        def to(value) = ChangeToValue.new(change_details, value)
        def from(value) = ChangeFromValue.new(change_details, value)

        def matches?(event_proc, &)
          raise_block_syntax_error if block_given?

          perform_change(event_proc) && change_details.changed?
        end

        def does_not_match?(event_proc, &)
          raise_block_syntax_error if block_given?

          perform_change(event_proc) && !change_details.changed?
        end

        def failure_message
          reason = Proc === @event_proc ? "is still #{@before_description}" : 'was not given a block'
          "expected #{change_details.value_representation} to have changed, but #{reason}"
        end

        def failure_message_when_negated
          "expected #{change_details.value_representation} not to have changed, but " +
            if Proc === @event_proc
              "did change from #{@before_description} to #{description_of(change_details.actual_after)}"
            else
              'was not given a block'
            end
        end

        def description = "change #{change_details.value_representation}"

        private

        # Built late, because an alias renames the matcher after `new`, and the name is what
        # finds the block in the source.
        def change_details
          @change_details ||= ChangeDetails.new(matcher_name, @receiver, @message, &@block)
        end

        def relatively(delta, relativity, &) = ChangeRelatively.new(change_details, delta, relativity, &)

        # Described before the event runs, as the event may mutate the value.
        def perform_change(event_proc)
          @event_proc = event_proc
          change_details.perform_change(event_proc) { |before| @before_description = description_of(before) }
        end

        def raise_block_syntax_error
          raise SyntaxError, 'Block not received by the `change` matcher. ' \
                             'Perhaps you want to use `{ ... }` instead of do/end?'
        end
      end

      class ChangeRelatively < BaseMatcher
        include BlockExpectation

        def initialize(change_details, expected_delta, relativity, &comparer)
          super()
          @change_details = change_details
          @expected_delta = expected_delta
          @relativity = relativity
          @comparer = comparer
        end

        def matches?(event_proc)
          @event_proc = event_proc
          @change_details.perform_change(event_proc) && @comparer.call(@change_details.actual_delta)
        end

        def does_not_match?(_event_proc)
          raise NotImplementedError, "`expect { }.not_to change { }.#{@relativity}()` is not supported"
        end

        def failure_message
          reason = if Proc === @event_proc
                     "was changed by #{description_of(@change_details.actual_delta)}"
                   else
                     'was not given a block'
                   end
          "expected #{@change_details.value_representation} to have changed #{amount}, but #{reason}"
        end

        def description = "change #{@change_details.value_representation} #{amount}"

        private

        def amount = "#{@relativity.to_s.tr('_', ' ')} #{description_of(@expected_delta)}"
      end

      class SpecificValuesChange < BaseMatcher
        include BlockExpectation

        MATCH_ANYTHING = ::Object.ancestors.last

        def initialize(change_details, from, to)
          super()
          @change_details = change_details
          @expected_before = from
          @expected_after = to
          @other_end = nil
        end

        def matches?(event_proc)
          perform_change(event_proc) && @change_details.changed? && @matches_before &&
            values_match?(@expected_after, @change_details.actual_after)
        end

        def description = "change #{value} #{change_description}"

        def failure_message
          if !(Proc === @event_proc) then no_block_message
          elsif !@matches_before then wrong_start_message
          elsif !@change_details.changed?
            "expected #{value} to have changed #{change_description}, but did not change"
          else
            "expected #{value} to have changed to #{description_of(@expected_after)}, " \
              "but is now #{description_of(@change_details.actual_after)}"
          end
        end

        private

        def value = @change_details.value_representation

        # `from 1 to 2` or `to 2 from 1`, in the order they were given.
        def change_description = "#{near_end}#{" #{@other_end}" if @other_end}"

        def perform_change(event_proc)
          @event_proc = event_proc
          @change_details.perform_change(event_proc) do |before|
            @matches_before = values_match?(@expected_before, before)
            @before_description = description_of(before)
          end
        end

        def no_block_message
          "expected #{value} to have changed #{change_description}, but was not given a block"
        end

        def wrong_start_message
          "expected #{value} to have initially been #{description_of(@expected_before)}, " \
            "but was #{@before_description}"
        end
      end

      class ChangeFromValue < SpecificValuesChange
        def initialize(change_details, expected_before)
          super(change_details, expected_before, MATCH_ANYTHING)
        end

        def to(value)
          @expected_after = value
          @other_end = "to #{description_of(value)}"
          self
        end

        def does_not_match?(event_proc)
          raise NotImplementedError, '`expect { }.not_to change { }.to()` is not supported' if @other_end

          perform_change(event_proc) && !@change_details.changed? && @matches_before
        end

        def failure_message_when_negated
          return no_block_message unless Proc === @event_proc
          return wrong_start_message unless @matches_before

          "expected #{value} not to have changed, but did change from #{@before_description} " \
            "to #{description_of(@change_details.actual_after)}"
        end

        private

        def near_end = "from #{description_of(@expected_before)}"
      end

      class ChangeToValue < SpecificValuesChange
        def initialize(change_details, expected_after)
          super(change_details, MATCH_ANYTHING, expected_after)
        end

        def from(value)
          @expected_before = value
          @other_end = "from #{description_of(value)}"
          self
        end

        def does_not_match?(_event_proc)
          raise NotImplementedError, '`expect { }.not_to change { }.to()` is not supported'
        end

        private

        def near_end = "to #{description_of(@expected_after)}"
      end

      # Reads the watched value around the event.
      class ChangeDetails
        UNDEFINED = Module.new.freeze

        attr_reader :actual_after

        def initialize(matcher_name, receiver = nil, message = nil, &block)
          if receiver && !message
            raise ArgumentError, '`change` requires either an object and message ' \
                                 '(`change(obj, :msg)`) or a block (`change { }`). ' \
                                 'You passed an object but no message.'
          end

          @matcher_name = matcher_name
          @receiver = receiver
          @message = message
          @value_proc = block
          @actual_after = UNDEFINED
        end

        # Quotes the block's source, or names the method.
        def value_representation
          @value_representation ||= if @message
                                      "`#{method_notation}`"
                                    else
                                      snippet = Expectations::BlockSnippetExtractor.extract(@value_proc, @matcher_name)
                                      snippet ? "`#{snippet}`" : 'result'
                                    end
        end

        # Yields the value before running the event. False when there is no event to run.
        def perform_change(event_proc)
          @actual_before = current_value
          @before_hash = @actual_before.hash
          yield @actual_before if block_given?
          return false unless Proc === event_proc

          event_proc.call
          @actual_after = current_value
          @after_hash = @actual_after.hash
          true
        end

        # An object that was mutated is equal to itself, but its hash gives it away.
        def changed? = @actual_before != @actual_after || @before_hash != @after_hash

        def actual_delta = @actual_after - @actual_before

        private

        def current_value = @value_proc ? @value_proc.call : @receiver.__send__(@message)

        def method_notation
          Module === @receiver ? "#{@receiver}.#{@message}" : "#{Support.class_of(@receiver)}##{@message}"
        end
      end
    end
  end
end
