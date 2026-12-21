# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/formatter/json_report'

module SimpleCov
  module Formatter
    # Writes coverage/coverage.json.
    class JSONFormatter
      def format(result)
        SimpleCovJSONFormatter::ResultExporter.new(SimpleCovJSONFormatter::ResultHashFormatter.new(result).format).export
        puts output_message(result)
      end

      private

      # The run of spaces is upstream's; scripts match this line.
      def output_message(result)
        "JSON Coverage report generated for #{result.command_name} to #{::SimpleCov.coverage_path}.#{' ' * 9}" \
          "#{result.covered_lines} / #{result.total_lines} LOC (#{result.covered_percent.round(2)}%) covered."
      end
    end
  end
end
