# frozen_string_literal: true

require 'erb'
require_relative 'html_page'

module RSpec
  module Core
    module Formatters
      # Writes the elements of the HTML report.
      class HtmlPrinter
        include ERB::Util

        def initialize(output)
          @output = output
        end

        def print_html_start
          @output.puts HtmlPage::HEAD, HtmlPage::REPORT_HEADER
        end

        def print_example_group_start(group_id, description, number_of_parents)
          @output.puts "<div id=\"div_group_#{group_id}\" class=\"example_group passed\">",
                       "  <dl style=\"margin-left: #{(number_of_parents - 1) * 15}px;\">",
                       "  <dt id=\"example_group_#{group_id}\" class=\"passed\">#{h(description)}</dt>"
        end

        def print_example_group_end
          @output.puts '  </dl>', '</div>'
        end

        def print_example_passed(description, run_time)
          @output.puts "    <dd class=\"example passed\"><span class=\"passed_spec_name\">#{h(description)}</span>" \
                       "<span class='duration'>#{format_time(run_time)}s</span></dd>"
        end

        def print_example_failed(pending_fixed, description, run_time, failure_id, exception, extra_content)
          @output.puts "    <dd class=\"example #{pending_fixed ? 'pending_fixed' : 'failed'}\">",
                       "      <span class=\"failed_spec_name\">#{h(description)}</span>",
                       "      <span class=\"duration\">#{format_time(run_time)}s</span>",
                       "      <div class=\"failure\" id=\"failure_#{failure_id}\">"
          if exception
            @output.puts "        <div class=\"message\"><pre>#{h(exception[:message])}</pre></div>",
                         "        <div class=\"backtrace\"><pre>#{h(exception[:backtrace])}</pre></div>"
          end
          @output.puts extra_content if extra_content
          @output.puts '      </div>', '    </dd>'
        end

        def print_example_pending(description, pending_message)
          @output.puts '    <dd class="example not_implemented"><span class="not_implemented_spec_name">' \
                       "#{h(description)} (PENDING: #{h(pending_message)})</span></dd>"
        end

        def print_summary(duration, example_count, failure_count, pending_count)
          totals = "#{count(example_count, 'example')}, #{count(failure_count, 'failure')}"
          totals += ", #{pending_count} pending" if pending_count.positive?
          set_inner_html('duration', "Finished in <strong>#{format_time(duration)} seconds</strong>")
          set_inner_html('totals', totals)
          @output.puts '</div>', '</div>', '</body>', '</html>'
        end

        def flush
          @output.flush
        end

        def move_progress(percent_done)
          script "moveProgressBar('#{percent_done}');"
          flush
        end

        def make_header_red
          script "makeRed('rspec-header');"
        end

        def make_header_yellow
          script "makeYellow('rspec-header');"
        end

        def make_example_group_header_red(group_id)
          script "makeRed('div_group_#{group_id}');"
          script "makeRed('example_group_#{group_id}');"
        end

        def make_example_group_header_yellow(group_id)
          script "makeYellow('div_group_#{group_id}');"
          script "makeYellow('example_group_#{group_id}');"
        end

        private

        def script(code)
          @output.puts "    <script type=\"text/javascript\">#{code}</script>"
        end

        def set_inner_html(element_id, html)
          @output.puts "<script type=\"text/javascript\">document.getElementById('#{element_id}').innerHTML = " \
                       "\"#{html}\";</script>"
        end

        def format_time(seconds) = format('%.5f', seconds)

        def count(number, noun) = "#{number} #{noun}#{'s' unless number == 1}"
      end
    end
  end
end
