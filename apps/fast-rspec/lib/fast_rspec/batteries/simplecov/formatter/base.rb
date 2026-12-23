# frozen_string_literal: true

require 'pathname'
require 'fast_rspec/batteries/simplecov/formatter'

module SimpleCov
  module Formatter
    # What our formatters have in common: where they write and what they say about it.
    class Base
      def initialize(silent: false, output_dir: nil)
        @silent = silent
        @output_dir = output_dir
      end

      private

      # On stderr: the suite's own output may be read by another program.
      def emit_status(result)
        ExitCodes.print_error(output_message(result)) unless @silent
      end

      def output_message(result)
        statistics = result.coverage_statistics.filter_map { |criterion, stats| summary(criterion, stats) }
        ["#{message_prefix}Coverage report generated for #{result.command_name} to #{displayable_output_path}",
         *statistics].join("\n")
      end

      def summary(criterion, stats)
        return if stats.total.zero? && criterion != :line

        percent = Color.colorize_percent(::SimpleCov.round_coverage(stats.percent))
        "#{criterion.capitalize} coverage: #{stats.covered} / #{stats.total} (#{percent})"
      end

      def message_prefix = ''

      def output_path = @output_dir || ::SimpleCov.coverage_path

      # The file to open, below output_path.
      def entry_point_filename = nil

      def displayable_output_path = File.join(*[displayable_directory, entry_point_filename].compact)

      # Relative inside the working directory.
      def displayable_directory
        relative = Pathname.new(output_path).relative_path_from(Pathname.pwd).to_s
        relative.start_with?('..') ? output_path : relative
      rescue ArgumentError
        output_path # was given as relative, or is on another drive
      end
    end
  end
end
