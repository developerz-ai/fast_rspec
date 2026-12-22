# frozen_string_literal: true

module RSpec
  module Core
    module Notifications
      # All results so far, sent when the suite has finished.
      class ExamplesNotification
        PENDING_HEADER = "\nPending: (Failures listed here are expected and do not affect your suite's status)\n"

        def initialize(reporter)
          @reporter = reporter
        end

        def examples = @reporter.examples

        def failed_examples = @reporter.failed_examples

        def pending_examples = @reporter.pending_examples

        def notifications = @notifications ||= notifications_for(examples)

        def failure_notifications = @failure_notifications ||= notifications_for(failed_examples)

        def pending_notifications = @pending_notifications ||= notifications_for(pending_examples)

        def fully_formatted_failed_examples(colorizer = Formatters::ConsoleCodes)
          format_numbered("\nFailures:\n", failure_notifications, colorizer)
        end

        def fully_formatted_pending_examples(colorizer = Formatters::ConsoleCodes)
          return if RSpec.configuration.pending_failure_output == :skip

          format_numbered(PENDING_HEADER, pending_notifications, colorizer)
        end

        private

        def notifications_for(examples)
          examples.map { |example| ExampleNotification.for(example) }
        end

        def format_numbered(header, notifications, colorizer)
          notifications.each.with_index(1).inject(+header) do |text, (notification, number)|
            text << notification.fully_formatted(number, colorizer)
          end
        end
      end
    end
  end
end
