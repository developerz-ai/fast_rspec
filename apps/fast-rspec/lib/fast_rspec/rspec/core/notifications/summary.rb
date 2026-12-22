# frozen_string_literal: true

module RSpec
  module Core
    module Notifications
      # Totals, timings and how to rerun the failures.
      SummaryNotification = Struct.new(:duration, :examples, :failed_examples, :pending_examples, :load_time,
                                       :errors_outside_of_examples_count)

      class SummaryNotification
        include ShellEscape

        def example_count = examples.size

        def failure_count = failed_examples.size

        def pending_count = pending_examples.size

        def totals_line
          parts = [pluralize(example_count, 'example'), pluralize(failure_count, 'failure')]
          parts << "#{pending_count} pending" if pending_count.positive?
          if errors_outside_of_examples_count.positive?
            parts << "#{pluralize(errors_outside_of_examples_count, 'error')} occurred outside of examples"
          end
          parts.join(', ')
        end

        def colorized_totals_line(colorizer = Formatters::ConsoleCodes)
          colorizer.wrap(totals_line, totals_color)
        end

        def colorized_rerun_commands(colorizer = Formatters::ConsoleCodes)
          config = RSpec.configuration
          commands = failed_examples.map do |example|
            "#{colorizer.wrap("rspec #{rerun_argument_for(example)}", config.failure_color)} " \
              "#{colorizer.wrap("# #{example.full_description}", config.detail_color)}"
          end
          "\nFailed examples:\n\n#{commands.join("\n")}"
        end

        def formatted_duration = Formatters::Helpers.format_duration(duration)

        def formatted_load_time = Formatters::Helpers.format_duration(load_time)

        def fully_formatted(colorizer = Formatters::ConsoleCodes)
          text = "\nFinished in #{formatted_duration} (files took #{formatted_load_time} to load)\n" \
                 "#{colorized_totals_line(colorizer)}\n"
          text += "#{colorized_rerun_commands(colorizer)}\n" unless failed_examples.empty?
          text
        end

        private

        def pluralize(count, noun) = Formatters::Helpers.pluralize(count, noun)

        def totals_color
          config = RSpec.configuration
          if failure_count.positive? || errors_outside_of_examples_count.positive?
            config.failure_color
          else
            pending_count.positive? ? config.pending_color : config.success_color
          end
        end

        # `file:line` reads better, but examples defined in a loop share it: those need their id.
        def rerun_argument_for(example)
          location = example.location_rerun_argument
          shared_locations.key?(location) ? conditionally_quote(example.id) : location
        end

        def shared_locations
          @shared_locations ||= RSpec.world.all_examples.map(&:location_rerun_argument).tally
                                     .select { |_location, count| count > 1 }
        end
      end
    end
  end
end
