# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # The reporter of a worker: remembers the events of a unit for the parent to replay.
      class Recorder
        EXAMPLES = %i[example_started example_finished uneventful_passes].freeze
        private_constant :EXAMPLES

        # An error that no example can be blamed for.
        def self.error_event(description) = [:non_example_error, "\nAn error occurred while #{description}\n"]

        def self.error?(event) = event.first == :non_example_error

        # With `transfer` results are made ready to be sent to another process.
        def initialize(configuration, captured_output, listeners, transfer:)
          @configuration = configuration
          @captured_output = captured_output
          @listeners = listeners
          @transfer = transfer
          @events = []
          @indexes = {}.compare_by_identity
          @metadata_before = nil
          @started = {}.compare_by_identity
          @failures = 0
          @interrupted = @between_examples = false
        end

        def record(unit)
          @indexes = {}.compare_by_identity
          @failures = 0
          [unit.examples, unit.groups].each { |list| list.each_with_index { |item, i| @indexes[item] = i } }
          yield self
        ensure
          # The process goes on with other units, which may come before this one in serial order. If
          # the suite itself asked to stop, the parent has to know.
          if @transfer && RSpec.world.wants_to_quit && !@interrupted
            add(:quit) unless fail_fast_limit_met?
            RSpec.world.wants_to_quit = false
          end
          # Threads run the very examples that the parent is to report. With `--fail-fast` it may never
          # do that, and if the unit has failed it runs again.
          @started.each { |example, metadata| example.forget_run(metadata) } unless @transfer
        end

        # After Ctrl-C: the example that is running is the last one of this process.
        def interrupt
          @interrupted = RSpec.world.wants_to_quit = true
        end

        # Records what the block causes and returns it. An exception that no example keeps to itself ends the unit:
        # what came before it is not to be taken for the next one's.
        def events
          @captured_output.during do
            yield
            take_output
          end
          # A string costs a tenth of what as many numbers cost to send.
          @events.each { |event| event[1] = event[1].pack('q*') if event.first == :uneventful_passes }
        ensure
          @events = []
        end

        # The position of the example that has begun and not ended, if there is one.
        def running
          kind, index = @events.reverse_each.find { |event| EXAMPLES.include?(event.first) }
          index if kind == :example_started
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
          @metadata_before = (example.metadata.dup if example.metadata_touched?)
          @started[example] = @metadata_before unless @transfer
          # Nobody can have printed anything since the example before it finished.
          take_output unless @between_examples
          @events << [:example_started, @indexes[example]]
          @listeners.tell(:example_started, example)
        end

        def example_finished(example)
          add_result(example) unless uneventful_pass?(example) && add_uneventful_pass(example)
          @between_examples = @listeners.none?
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

        # In place of its start, unless anything happened since: that has to be replayed in between.
        # One event for as many of them as follow each other.
        def add_uneventful_pass(example)
          take_output
          return false unless @events.last.first == :example_started

          _, index = @events.pop
          @events << [:uneventful_passes, []] unless @events.last&.first == :uneventful_passes
          result = example.execution_result
          @events.last.last.push(index, nanoseconds(result.started_at), nanoseconds(result.finished_at))
        end

        def nanoseconds(time) = (time.to_i * 1_000_000_000) + time.nsec

        def add(*event)
          take_output
          @events << event
        end

        def take_output
          @between_examples = false
          @captured_output.take { |stream, text| @events << [:output, stream, text] }
        end
      end
    end
  end
end
