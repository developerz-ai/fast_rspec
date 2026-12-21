# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      class DeprecationFormatter
        class ImmediatePrinter
          attr_reader :deprecation_stream, :summary_stream, :deprecation_formatter

          def initialize(deprecation_stream, summary_stream, deprecation_formatter)
            @deprecation_stream = deprecation_stream
            @summary_stream = summary_stream
            @deprecation_formatter = deprecation_formatter
          end

          def print_deprecation_message(data)
            deprecation_stream.puts deprecation_formatter.deprecation_message_for(data).to_s
          end

          def deprecation_summary
            count = deprecation_formatter.count
            deprecation_stream.summarize(summary_stream, count) if count.positive?
          end
        end

        class DelayedPrinter
          TOO_MANY_USES_LIMIT = 4

          attr_reader :deprecation_stream, :summary_stream, :deprecation_formatter

          def initialize(deprecation_stream, summary_stream, deprecation_formatter)
            @deprecation_stream = deprecation_stream
            @summary_stream = summary_stream
            @deprecation_formatter = deprecation_formatter
            @uses = Hash.new(0)
            @lines = Hash.new { |lines, message| lines[message] = [] }
          end

          def print_deprecation_message(data)
            message = deprecation_formatter.deprecation_message_for(data)
            uses = (@uses[message] += 1)
            return if uses > TOO_MANY_USES_LIMIT

            @lines[message] << (uses == TOO_MANY_USES_LIMIT ? message.too_many_warnings_message : message.to_s)
          end

          def deprecation_summary
            return if @lines.empty?

            print_deferred_deprecation_warnings
            deprecation_stream.puts RAISE_ERROR_CONFIG_NOTICE
            summary_stream.puts "\n#{Helpers.pluralize(deprecation_formatter.count, 'deprecation warning')} total"
          end

          def print_deferred_deprecation_warnings
            deprecation_stream.puts "\nDeprecation Warnings:\n\n"
            @lines.sort_by { |message, _lines| message.type }.each do |_message, lines|
              lines.each { |line| deprecation_stream.puts line }
              deprecation_stream.puts
            end
          end
        end
      end
    end
  end
end
