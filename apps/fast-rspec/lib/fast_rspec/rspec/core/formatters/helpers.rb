# frozen_string_literal: true

require_relative '../shell_escape'

module RSpec
  module Core
    module Formatters
      # Wording shared by formatters.
      module Helpers
        SUB_SECOND_PRECISION = 5
        DEFAULT_PRECISION = 2

        class << self
          # "1 minute 14.27 seconds"
          def format_duration(duration)
            precision = duration_precision(duration)
            return pluralize(format_seconds(duration, precision), 'second') unless duration > 60

            minutes = (duration.round / 60).to_i
            seconds = format_seconds(duration - (minutes * 60), precision)
            "#{pluralize(minutes, 'minute')} #{pluralize(seconds, 'second')}"
          end

          def format_seconds(float, precision = nil)
            return '0' if float.negative?

            precision ||= float < 1 ? SUB_SECOND_PRECISION : DEFAULT_PRECISION
            strip_trailing_zeroes(format("%.#{precision}f", float))
          end

          def pluralize(count, string)
            return "#{count} #{string}" if count.to_f == 1 # rubocop:disable Lint/FloatComparison -- "1.0 second"

            "#{count} #{string}#{string.end_with?('s') ? 'es' : 's'}"
          end

          # Merges ids of the same file: ["a.rb[1:1]", "a.rb[1:2]"] becomes ["a.rb[1:1,1:2]"].
          def organize_ids(ids)
            ids.map { |id| Example.parse_id(id) }.group_by(&:first).sort.map do |file, parsed|
              scoped_ids = parsed.map(&:last).sort_by { |id| id.split(':').map(&:to_i) }
              ShellEscape.conditionally_quote("#{file}[#{scoped_ids.join(',')}]")
            end
          end

          private

          def duration_precision(duration)
            if duration < 1 then SUB_SECOND_PRECISION
            elsif duration < 120 then DEFAULT_PRECISION
            elsif duration < 300 then 1
            else 0
            end
          end

          def strip_trailing_zeroes(string)
            string.include?('.') ? string.sub(/\.?0+\z/, '') : string
          end
        end
      end
    end
  end
end
