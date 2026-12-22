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
          output.puts "#{indentation}#{notification.group.description.strip}"
          @group_level += 1
        end

        def example_group_finished(_notification)
          @group_level -= 1 if @group_level.positive?
        end

        def example_passed(passed)
          print_result(passed.example, '', :success)
        end

        def example_pending(pending)
          print_result(pending.example, " (PENDING: #{pending.example.execution_result.pending_message})", :pending)
        end

        def example_failed(failure)
          @failure_index += 1
          print_result(failure.example, " (FAILED - #{@failure_index})", :failure)
        end

        # A running example is printed only once it has finished, so its messages have to wait.
        def message(notification)
          if @example_running
            @messages << notification.message
          else
            output.puts "#{indentation}#{notification.message}"
          end
        end

        private

        def print_result(example, suffix, color)
          output.puts ConsoleCodes.wrap("#{indentation}#{example.description.strip}#{suffix}", color)
          @messages.each { |message| output.puts "#{indentation(1)}#{message}" }
          @messages.clear
          @example_running = false
        end

        def indentation(offset = 0) = '  ' * (@group_level + offset)
      end
    end
  end
end
