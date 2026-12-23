# frozen_string_literal: true

module SimpleCov
  module Formatter
    # A plain-text list of every group's files. Returns it, prints nothing.
    class SimpleFormatter
      def format(result)
        criterion = ::SimpleCov.coverage_statistics_key(::SimpleCov.primary_coverage)
        result.groups.map do |name, files|
          rows = files.map { |file| "#{file.filename} (coverage: #{file.covered_percent(criterion).floor(2)}%)\n" }
          "Group: #{name}\n#{'=' * 40}\n#{rows.join}\n"
        end.join
      end
    end
  end
end
