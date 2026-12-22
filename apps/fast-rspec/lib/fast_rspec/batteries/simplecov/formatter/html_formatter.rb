# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module Formatter
    # Writes coverage/index.html, one file that needs no assets and no network.
    class HTMLFormatter
      # The simplecov-html release we stand in for.
      VERSION = '0.12.3'

      autoload :FileTable,  'fast_rspec/batteries/simplecov/formatter/html/file_table'
      autoload :Markup,     'fast_rspec/batteries/simplecov/formatter/html/markup'
      autoload :Page,       'fast_rspec/batteries/simplecov/formatter/html/page'
      autoload :SCRIPT,     'fast_rspec/batteries/simplecov/formatter/html/script'
      autoload :SourceView, 'fast_rspec/batteries/simplecov/formatter/html/source_view'
      autoload :STYLE,      'fast_rspec/batteries/simplecov/formatter/html/style'

      def format(result)
        File.open(File.join(output_path, 'index.html'), 'w') { |io| Page.new(result).write(io) }
        puts output_message(result)
      end

      def output_message(result)
        "Coverage report generated for #{result.command_name} to #{output_path}. " \
          "#{result.covered_lines} / #{result.total_lines} LOC (#{result.covered_percent.round(2)}%) covered."
      end

      private

      def output_path = ::SimpleCov.coverage_path
    end
  end
end
