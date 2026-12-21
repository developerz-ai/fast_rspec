# frozen_string_literal: true

module RSpec
  module Expectations
    # Collects the failures of an `aggregate_failures` block instead of stopping at the first.
    class FailureAggregator
      # What a failed expectation returns inside the block. Its text explains itself, since
      # code that goes on to use the value tends to print it.
      class AggregatedFailure
        MESSAGE =
          'AggregatedFailure: This method caused a failure which has been ' \
          'suppressed to be aggregated into our failure report by returning ' \
          'this value, further errors can be ignored.'

        def inspect = MESSAGE
      end

      AGGREGATED_FAILURE = AggregatedFailure.new

      attr_reader :block_label, :metadata, :failures, :other_errors

      def initialize(block_label, metadata)
        @block_label = block_label
        @metadata = metadata
        @failures = []
        @other_errors = []
        @seen_source_ids = {}
      end

      def aggregate
        Support.with_failure_notifier(self) do
          yield
        rescue ExpectationNotMetError => e
          # Raised past the notifier, e.g. by minitest's assertions.
          failures << e
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
          other_errors << e
        end

        report
      end

      # The failure notifier. A `source_id` marks failures of one mock expectation, which would
      # otherwise repeat on every call.
      def call(failure, options)
        source_id = options[:source_id]
        return if source_id && @seen_source_ids.key?(source_id)

        @seen_source_ids[source_id] = true
        failure.set_backtrace(caller) unless failure.backtrace
        failures << failure
        AGGREGATED_FAILURE
      end

      private

      def report
        errors = failures + other_errors
        return true if errors.empty?

        Support.notify_failure(errors.one? ? errors.first : MultipleExpectationsNotMetError.new(self))
      end
    end

    class MultipleExpectationsNotMetError
      # Frames that are neither ours nor the user's.
      EXCLUDED_FRAMES = Regexp.union(CallerFilter::IGNORE_REGEX,
                                     *%w[/lib\d*/ruby/ bin/ exe/rspec /lib/bundler/ /exe/bundle: org/jruby/]
                                       .map { |pattern| Regexp.new(pattern) })
      private_constant :EXCLUDED_FRAMES

      attr_reader :all_exceptions

      def initialize(failure_aggregator)
        @failure_aggregator = failure_aggregator
        @all_exceptions = failures + other_errors
      end

      def failures = @failure_aggregator.failures
      def other_errors = @failure_aggregator.other_errors
      def aggregation_block_label = @failure_aggregator.block_label
      def aggregation_metadata = @failure_aggregator.metadata

      def message
        @message ||= ["#{summary}:", *all_exceptions.each_with_index.map { |e, i| enumerated(e, i) }].join("\n\n")
      end

      def summary
        label = " #{aggregation_block_label.inspect}" if aggregation_block_label
        "Got #{exception_count_description} from failure aggregation block#{label}"
      end

      def exception_count_description
        counts = [pluralize('failure', failures.size)]
        counts << pluralize('other error', other_errors.size) if other_errors.any?
        counts.join(' and ')
      end

      private

      def pluralize(noun, count) = "#{count} #{noun}#{'s' unless count == 1}"

      def enumerated(exception, index)
        text = index < failures.size ? exception.message : "#{exception.class}: #{exception.message}"
        first, *rest = "#{text}\n#{location_of(exception)}".strip.lines
        rest.map! { |line| line.match?(/\S/) ? "#{' ' * label_width}#{line}" : line }
        "#{label(index).ljust(label_width)}#{first}#{rest.join}"
      end

      def label(index) = "  #{index + 1}) "

      # Lines up with the first label after the failures, as upstream does.
      def label_width = label(failures.size).size

      def location_of(exception)
        backtrace = exception.backtrace
        line = backtrace.find { |frame| !EXCLUDED_FRAMES.match?(frame) }
        return backtrace.first unless line

        line.sub(/(\A|\s)#{Regexp.escape(File.expand_path('.'))}(#{File::SEPARATOR}|\s|\Z)/, '\1.\2')
      end
    end
  end
end
