# frozen_string_literal: true

module RSpec
  module Core
    module Notifications
      # For an example that is running or has passed; subclasses describe the other outcomes.
      class ExampleNotification < Struct.new(:example) # rubocop:disable Style/StructInheritance -- needs `super` in subclasses
        private_class_method :new

        def self.for(example)
          result = example.execution_result
          return SkippedExampleNotification.new(example) if result.example_skipped?

          case result.status
          when :pending, :failed then notification_class_for(result).new(example)
          else new(example)
          end
        end

        def self.notification_class_for(result)
          return PendingExampleFixedNotification if result.pending_fixed?

          result.status == :pending ? PendingExampleFailedAsExpectedNotification : FailedExampleNotification
        end
        private_class_method :notification_class_for
      end

      # Adds access to the failure, formatted or in parts.
      class FailedExampleNotification < ExampleNotification
        public_class_method :new

        def initialize(example, exception_presenter = Formatters::ExceptionPresenter::Factory.new(example).build)
          @exception_presenter = exception_presenter
          super(example)
        end

        def exception = @exception_presenter.exception

        def description = @exception_presenter.description

        def message_lines = @exception_presenter.message_lines

        def colorized_message_lines(colorizer = Formatters::ConsoleCodes)
          @exception_presenter.colorized_message_lines(colorizer)
        end

        def formatted_backtrace = @exception_presenter.formatted_backtrace

        def colorized_formatted_backtrace(colorizer = Formatters::ConsoleCodes)
          @exception_presenter.colorized_formatted_backtrace(colorizer)
        end

        def fully_formatted(failure_number, colorizer = Formatters::ConsoleCodes)
          @exception_presenter.fully_formatted(failure_number, colorizer)
        end

        def fully_formatted_lines(failure_number, colorizer = Formatters::ConsoleCodes)
          @exception_presenter.fully_formatted_lines(failure_number, colorizer)
        end
      end

      class PendingExampleFixedNotification < FailedExampleNotification; end

      class PendingExampleFailedAsExpectedNotification < FailedExampleNotification; end

      class SkippedExampleNotification < ExampleNotification
        public_class_method :new

        def fully_formatted(pending_number, colorizer = Formatters::ConsoleCodes)
          location = RSpec.configuration.backtrace_formatter.backtrace_line(example.location)
          reason = Formatters::ExceptionPresenter::PENDING_DETAIL_FORMATTER.call(example, colorizer)

          "#{colorizer.wrap("\n  #{pending_number}) #{example.full_description}", :pending)}\n     #{reason}\n" \
            "#{colorizer.wrap("     # #{location}\n", :detail)}"
        end
      end
    end
  end
end
