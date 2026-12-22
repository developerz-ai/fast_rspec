# frozen_string_literal: true

require_relative 'console_codes'

module RSpec
  module Core
    module Formatters
      # `--profile`, for formatters without a profile section of their own.
      class ProfileFormatter
        Formatters.register self, :dump_profile

        attr_reader :output

        def initialize(output)
          @output = output
        end

        def dump_profile(profile)
          dump_slowest_examples(profile)
          dump_slowest_groups(profile) unless profile.slowest_groups.empty?
        end

        private

        def dump_slowest_examples(profile)
          output.puts "\nTop #{profile.slowest_examples.size} slowest examples " \
                      "(#{Helpers.format_seconds(profile.slow_duration)} seconds, " \
                      "#{profile.percentage}% of total time):\n"

          profile.slowest_examples.each do |example|
            output.puts "  #{example.full_description}"
            output.puts "    #{seconds(example.execution_result.run_time)} #{format_location(example.location)}"
          end
        end

        def dump_slowest_groups(profile)
          output.puts "\nTop #{profile.slowest_groups.size} slowest example groups:"

          profile.slowest_groups.each do |location, group|
            total = "#{Helpers.format_seconds(group[:total_time])} seconds"
            count = Helpers.pluralize(group[:count], 'example')
            output.puts "  #{group[:description]}"
            output.puts "    #{seconds(group[:average])} average (#{total} / #{count}) #{location}"
          end
        end

        def seconds(duration)
          "#{bold(Helpers.format_seconds(duration))} #{bold('seconds')}"
        end

        def format_location(location)
          RSpec.configuration.backtrace_formatter.backtrace_line(location.to_s.split(':in `block').first)
        end

        def bold(text) = ConsoleCodes.wrap(text, :bold)
      end
    end
  end
end
