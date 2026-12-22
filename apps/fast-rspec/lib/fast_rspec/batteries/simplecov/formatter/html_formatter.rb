# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/formatter/base'

module SimpleCov
  module Formatter
    # Writes coverage/index.html, one file that needs no assets and no network, and coverage.json.
    class HTMLFormatter < Base
      # The last simplecov-html release that was a gem of its own.
      VERSION = '0.13.2'

      autoload :FileTable,  'fast_rspec/batteries/simplecov/formatter/html/file_table'
      autoload :Markup,     'fast_rspec/batteries/simplecov/formatter/html/markup'
      autoload :Page,       'fast_rspec/batteries/simplecov/formatter/html/page'
      autoload :SCRIPT,     'fast_rspec/batteries/simplecov/formatter/html/script'
      autoload :SourceView, 'fast_rspec/batteries/simplecov/formatter/html/source_view'
      autoload :STYLE,      'fast_rspec/batteries/simplecov/formatter/html/style'

      def format(result)
        JSONFormatter.write(result, output_path)
        AtomicFile.write(File.join(output_path, entry_point_filename)) { |io| Page.new(result).write(io) }
        emit_status(result)
      end

      private

      def entry_point_filename = 'index.html'
    end
  end
end
