# frozen_string_literal: true

require_relative 'base_text_formatter'
require_relative 'html_printer'

module RSpec
  module Core
    module Formatters
      # A page that is written while the suite runs and can be watched in a browser.
      class HtmlFormatter < BaseFormatter
        Formatters.register self, :start, :example_group_started, :start_dump, :example_started, :example_passed,
                            :example_failed, :example_pending, :dump_summary

        def initialize(output)
          super
          @printer = HtmlPrinter.new(output)
          @group_number = @example_number = 0
          @failed_examples = [] # derived formatters read it
          @header_red = @group_red = false
        end

        def start(notification)
          super
          @printer.print_html_start
          @printer.flush
        end

        def example_group_started(notification)
          super
          group = notification.group
          @printer.print_example_group_end if @group_number.positive?
          @group_number += 1
          @group_red = false
          @printer.print_example_group_start(@group_number, group.description, group.parent_groups.size)
          @printer.flush
        end

        def start_dump(_notification)
          @printer.print_example_group_end
          @printer.flush
        end

        def example_started(_notification)
          @example_number += 1
        end

        def example_passed(passed)
          @printer.move_progress(percent_done)
          @printer.print_example_passed(passed.example.description, passed.example.execution_result.run_time)
          @printer.flush
        end

        def example_failed(failure)
          @failed_examples << failure.example
          redden_headers
          @printer.move_progress(percent_done)

          example = failure.example
          result = example.execution_result
          @printer.print_example_failed(result.pending_fixed, example.description, result.run_time,
                                        @failed_examples.size, exception_details(failure),
                                        extra_failure_content(failure))
          @printer.flush
        end

        def example_pending(pending)
          example = pending.example
          @printer.make_header_yellow unless @header_red
          @printer.make_example_group_header_yellow(@group_number) unless @group_red
          @printer.move_progress(percent_done)
          @printer.print_example_pending(example.description, example.execution_result.pending_message)
          @printer.flush
        end

        def dump_summary(summary)
          @printer.print_summary(summary.duration, summary.example_count, summary.failure_count, summary.pending_count)
          @printer.flush
        end

        private

        def redden_headers
          @printer.make_header_red unless @header_red
          @printer.make_example_group_header_red(@group_number) unless @group_red
          @header_red = @group_red = true
        end

        def percent_done
          return 100.0 unless @example_count.positive?

          (@example_number.to_f / @example_count * 1000).to_i / 10.0
        end

        def exception_details(failure)
          return unless failure.exception

          lines = failure.fully_formatted_lines(nil, Notifications::NullColorizer)
          # The first two are a blank line and the description, which the page shows elsewhere.
          { message: lines.drop(2).join("\n"), backtrace: failure.formatted_backtrace.join("\n") }
        end

        # Derived formatters override this to add HTML of their own, such as a screenshot.
        def extra_failure_content(failure)
          require 'fast_rspec/rspec/core/formatters/html_snippet_extractor'
          @snippet_extractor ||= HtmlSnippetExtractor.new
          formatter = RSpec.configuration.backtrace_formatter
          backtrace = (failure.exception.backtrace || []).filter_map { |line| formatter.backtrace_line(line) }
          "    <pre class=\"ruby\"><code>#{@snippet_extractor.snippet(backtrace)}</code></pre>"
        end
      end
    end
  end
end
