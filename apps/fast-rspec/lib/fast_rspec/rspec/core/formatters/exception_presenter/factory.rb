# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      class ExceptionPresenter
        # Builds the presenter for an example's outcome: failed, pending, fixed, or several
        # failures at once, which become a list numbered 1.1, 1.2, …
        class Factory
          # For exceptions whose own backtrace says nothing.
          module EmptyBacktraceFormatter
            def self.format_backtrace(*) = []
          end

          # Omits the frames a failure shares with the aggregate, which would be repeated for
          # each of them.
          class CommonBacktraceTruncater
            def initialize(parent)
              @parent = parent
            end

            def with_truncated_backtrace(child)
              own = child.backtrace
              parents = @parent.backtrace
              return child if own.nil? || own.empty? || parents.nil?

              common = own.reverse.zip(parents.reverse).take_while { |line, parent_line| line == parent_line }.size
              return child if common.zero? || common == own.size

              child = child.dup
              child.set_backtrace(own.first(own.size - common))
              child
            end
          end

          def initialize(example)
            @example = example
            @result = example.execution_result
            @exception = @result.status == :pending ? @result.pending_exception : @result.exception
          end

          def build
            ExceptionPresenter.new(@exception, @example, with_sub_failures(@exception, options))
          end

          private

          def options
            return fixed_options if @result.pending_fixed?

            @result.status == :pending ? pending_options : {}
          end

          def fixed_options
            {
              description: "#{@example.full_description} FIXED",
              message_color: RSpec.configuration.fixed_color,
              failure_lines: ["Expected pending '#{@result.pending_message}' to fail. No error was raised."]
            }
          end

          def pending_options
            config = RSpec.configuration
            options = { message_color: config.pending_color, detail_formatter: PENDING_DETAIL_FORMATTER }
            options[:backtrace_formatter] = EmptyBacktraceFormatter if config.pending_failure_output == :no_backtrace
            options
          end

          def with_sub_failures(exception, options)
            return options unless exception.is_a?(MultipleExceptionError::InterfaceTag)

            color = options.fetch(:message_color) { RSpec.configuration.failure_color }
            options = options.merge(
              failure_lines: [],
              detail_formatter: summary_formatter(exception, options[:detail_formatter], color),
              extra_detail_formatter: sub_failures_formatter(exception, color)
            )
            options[:backtrace_formatter] = EmptyBacktraceFormatter if exception.aggregation_metadata[:hide_backtrace]
            options
          end

          def summary_formatter(exception, detail_formatter, color)
            lambda do |example, colorizer|
              hidden = exception.aggregation_metadata[:hide_backtrace]
              summary = hidden ? "Got #{exception.exception_count_description}:" : "#{exception.summary}."
              [detail_formatter&.call(example, colorizer), colorizer.wrap(summary, color)].compact
            end
          end

          def sub_failures_formatter(exception, color)
            lambda do |failure_number, colorizer|
              exception.all_exceptions.each.with_index(1).flat_map do |failure, index|
                number = failure_number ? "#{failure_number}.#{index}" : index.to_s
                sub_failure_presenter(exception, failure, color).fully_formatted_lines(number, colorizer)
              end
            end
          end

          def sub_failure_presenter(parent, failure, color)
            options = with_sub_failures(
              failure, description: nil, indentation: 0, message_color: color, skip_shared_group_trace: true
            )
            ExceptionPresenter.new(CommonBacktraceTruncater.new(parent).with_truncated_backtrace(failure), @example,
                                   options)
          end
        end
      end
    end
  end
end
