# frozen_string_literal: true

require_relative 'base_text_formatter'
require_relative 'console_codes'

module RSpec
  module Core
    module Formatters
      # The descriptions of groups and examples, indented by nesting.
      class DocumentationFormatter < BaseTextFormatter
        Formatters.register self, :example_started, :example_group_started, :example_group_finished,
                            :example_passed, :example_pending, :example_failed

        def initialize(output)
          super
          @group_level = 0
          @failure_index = 0
          @example_running = false
          @messages = []
        end

        def example_started(_notification)
          @example_running = true
        end

        def example_group_started(notification)
          output.puts if @group_level.zero?
          output.puts "#{current_indentation}#{notification.group.description.strip}"
          @group_level += 1
        end

        def example_group_finished(_notification)
          @group_level -= 1 if @group_level.positive?
        end

        def example_passed(passed)
          print_result(passed_output(passed.example))
        end

        def example_pending(pending)
          print_result(pending_output(pending.example, pending.example.execution_result.pending_message))
        end

        def example_failed(failure)
          print_result(failure_output(failure.example))
        end

        # A running example is printed only once it has finished, so its messages have to wait.
        def message(notification)
          if @example_running
            @messages << notification.message
          else
            output.puts "#{current_indentation}#{notification.message}"
          end
        end

        private

        # Formatters derived from this one call and override what follows, down to the names.

        def passed_output(example) = result_line(example, '', :success)

        def pending_output(example, message) = result_line(example, " (PENDING: #{message})", :pending)

        def failure_output(example) = result_line(example, " (FAILED - #{next_failure_index})", :failure)

        def next_failure_index = @failure_index += 1

        def current_indentation(offset = 0) = '  ' * (@group_level + offset)

        def flush_messages
          @messages.each { |message| output.puts "#{current_indentation(1)}#{message}" }
          @messages.clear
        end

        def result_line(example, suffix, color)
          ConsoleCodes.wrap("#{current_indentation}#{example.description.strip}#{suffix}", color)
        end

        def print_result(line)
          output.puts line
          flush_messages
          @example_running = false
        end
      end
    end
  end
end
