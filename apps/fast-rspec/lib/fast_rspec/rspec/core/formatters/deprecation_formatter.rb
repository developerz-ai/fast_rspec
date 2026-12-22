# frozen_string_literal: true

require_relative 'helpers'

module RSpec
  module Core
    module Formatters
      # Prints each deprecation once: at once when writing to a file, otherwise at the end,
      # grouped, so that they neither interrupt the progress output nor drown the results.
      class DeprecationFormatter
        # Every run has one of these formatters, but few have something for it to print.
        { 'messages' => %i[GeneratedDeprecationMessage SpecifiedDeprecationMessage],
          'printers' => %i[DelayedPrinter ImmediatePrinter],
          'streams' => %i[FileStream RaiseErrorStream] }.each do |file, constants|
          constants.each { |name| autoload name, "fast_rspec/rspec/core/formatters/deprecation_formatter/#{file}" }
        end

        Formatters.register self, :deprecation, :deprecation_summary

        RAISE_ERROR_CONFIG_NOTICE = <<~NOTICE

          If you need more of the backtrace for any of these deprecations to
          identify where to make the necessary changes, you can configure
          `config.raise_errors_for_deprecations!`, and it will turn the
          deprecation warnings into errors, giving you the full backtrace.
        NOTICE

        DEPRECATION_STREAM_NOTICE = 'Pass `--deprecation-out` or set `config.deprecation_stream` to a file for ' \
                                    'full output.'
        TOO_MANY_WARNINGS_NOTICE = 'Too many similar deprecation messages reported, disregarding further reports. ' \
                                   "#{DEPRECATION_STREAM_NOTICE}".freeze

        attr_reader :count, :deprecation_stream, :summary_stream
        alias output deprecation_stream

        def initialize(deprecation_stream, summary_stream)
          @deprecation_stream = deprecation_stream
          @summary_stream = summary_stream
          @seen = Set.new
          @count = 0
        end

        def deprecation(notification)
          return if @seen.include?(notification)

          @count += 1
          printer.print_deprecation_message(notification)
          @seen << notification
        end

        def deprecation_summary(_notification)
          printer.deprecation_summary if count.positive?
        end

        # @private
        def printer
          @printer ||= case deprecation_stream
                       when File then ImmediatePrinter.new(FileStream.new(deprecation_stream), summary_stream, self)
                       when RaiseErrorStream then ImmediatePrinter.new(deprecation_stream, summary_stream, self)
                       else DelayedPrinter.new(deprecation_stream, summary_stream, self)
                       end
        end

        # @private
        def self.message_for(data)
          (data.message ? SpecifiedDeprecationMessage : GeneratedDeprecationMessage).new(data)
        end

        # @private
        def deprecation_message_for(data) = self.class.message_for(data)
      end
    end

    class DeprecationError < StandardError
    end
  end
end
