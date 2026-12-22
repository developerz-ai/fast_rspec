# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # The reporter of a worker: remembers the events of a unit for the parent to replay.
      class Recorder
        # An error that no example can be blamed for.
        def self.error_event(description) = [:non_example_error, "\nAn error occurred while #{description}\n"]

        # With `transfer` results are made ready to be sent to another process.
        def initialize(configuration, captured_output, listeners, transfer:)
          @configuration = configuration
          @captured_output = captured_output
          @listeners = listeners
          @transfer = transfer
          @events = []
          @indexes = {}.compare_by_identity
          @metadata_before = nil
          @failures = 0
        end

        def record(unit)
          @indexes = {}.compare_by_identity
          @failures = 0
          [unit.examples, unit.groups].each { |list| list.each_with_index { |item, i| @indexes[item] = i } }
          yield self
        ensure
          # The process goes on with other units, which may come before this one in serial order.
          RSpec.world.wants_to_quit = false if fail_fast_limit_met?
          # Threads leave their results on the very examples that the parent is to report, which
          # with `--fail-fast` it may never do.
          unit.examples.each(&:forget_result) unless @transfer
        end

        # Records what the block causes and returns it.
        def events
          @captured_output.during do
            yield
            take_output
          end
          events = @events
          @events = []
          events
        end

        def example_group_started(group)
          add(:group_started, @indexes[group]) if group.descendant_filtered_examples.any?
          @listeners.tell(:example_group_started, group)
        end

        def example_group_finished(group)
          add(:group_finished, @indexes[group]) if group.descendant_filtered_examples.any?
          @listeners.tell(:example_group_finished, group)
        end

        def example_started(example)
          @metadata_before = example.metadata.dup if example.metadata_built?
          add(:example_started, @indexes[example])
          @listeners.tell(:example_started, example)
        end

        def example_finished(example)
          add_result(example) unless uneventful_pass?(example) && merge_with_start(example)
          @listeners.tell(:example_finished, example)
        end

        # The parent derives these from the result.
        def example_passed(example) = @listeners.tell(:example_passed, example)
        def example_pending(example) = @listeners.tell(:example_pending, example)

        def example_failed(example)
          @failures += 1
          @listeners.tell(:example_failed, example)
        end

        def message(message)
          add(:message, message)
          @listeners.tell(:message, message)
        end

        def publish(event, options = {})
          Reporter.check_custom_event(event)
          add(:publish, event, @transfer ? options.transform_values { |value| Transfer.value(value) } : options)
        end

        # With `raise_errors_for_deprecations!` the example has to see the error.
        def deprecation(hash)
          add(:deprecation, hash)
          return unless @configuration.deprecation_stream.is_a?(Formatters::DeprecationFormatter::RaiseErrorStream)

          notification = Notifications::DeprecationNotification.from_hash(hash)
          raise DeprecationError, Formatters::DeprecationFormatter.message_for(notification).to_s
        end

        def notify_non_example_exception(exception, context_description)
          add(:non_example_error, Reporter.format_non_example_exception(exception, context_description))
        end

        def non_example_error(description)
          add(*Recorder.error_event(description))
        end

        # The parent counts the failures of the whole run, in serial order. Those of this unit come
        # before its later examples in any order, so they alone may stop it, as in a serial run.
        # Not on threads: they share `RSpec.world`, whose flag would stop them all.
        def fail_fast_limit_met?
          limit = @configuration.fail_fast
          return false unless @transfer && limit

          @failures >= (limit == true ? 1 : limit)
        end

        def register_listener(...) = @listeners.register(...)

        private

        def add_result(example)
          result = Result.take(example, @metadata_before)
          @metadata_before = nil
          add(:example_finished, @indexes[example], @transfer ? result.dump : result)
        end

        # Nearly every example: worth a form that costs little to send and to replay.
        def uneventful_pass?(example)
          example.execution_result.status == :passed && Result.changes_in(example, @metadata_before).all?(&:empty?)
        end

        # Not if anything happened since the start: that has to be replayed in between.
        def merge_with_start(example)
          take_output
          return false unless @events.last.first == :example_started

          times = example.execution_result.then { |result| [result.started_at, result.finished_at] }
          @events[-1] = [:uneventful_pass, @events.last.last, *times.map { |time| nanoseconds(time) }]
        end

        def nanoseconds(time) = (time.to_i * 1_000_000_000) + time.nsec

        def add(*event)
          take_output
          @events << event
        end

        def take_output
          @captured_output.take { |stream, text| @events << [:output, stream, text] }
        end
      end
    end
  end
end
