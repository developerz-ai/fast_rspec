# frozen_string_literal: true

require 'fast_rspec/rspec/support/encoded_string'
require_relative 'console_codes'
require_relative 'snippet_extractor'
require_relative 'syntax_highlighter'

module RSpec
  module Core
    module Formatters
      # Formats one exception of an example: the line that failed, the message, the backtrace
      # and the cause.
      class ExceptionPresenter
        PENDING_DETAIL_FORMATTER = proc do |example, colorizer|
          colorizer.wrap("# #{example.execution_result.pending_message}", :detail)
        end

        CAUSE_HEADER = ['------------------', '--- Caused by: ---'].freeze
        NO_DETAIL = proc {}
        private_constant :CAUSE_HEADER, :NO_DETAIL

        attr_reader :exception, :example, :description

        # Options, all optional: `description` (nil omits it), `message_color`, `indentation`,
        # `failure_lines` (instead of those derived from the exception), `backtrace_formatter`,
        # `skip_shared_group_trace`, and callables adding lines before the message
        # (`detail_formatter`) and at the end (`extra_detail_formatter`).
        def initialize(exception, example, options = {})
          config = RSpec.configuration
          @exception = exception
          @example = example
          @description = options.fetch(:description) { example.full_description }
          @message_color = options.fetch(:message_color) { config.failure_color }
          @backtrace_formatter = options.fetch(:backtrace_formatter) { config.backtrace_formatter }
          @detail_formatter = options.fetch(:detail_formatter, NO_DETAIL)
          @extra_detail_formatter = options.fetch(:extra_detail_formatter, NO_DETAIL)
          @indentation = options.fetch(:indentation, 2)
          @skip_shared_group_trace = options.fetch(:skip_shared_group_trace, false)
          @failure_lines = options[:failure_lines]
        end

        def message_lines
          failure_lines + shared_group_lines(Notifications::NullColorizer)
        end

        def colorized_message_lines(colorizer = ConsoleCodes)
          (failure_lines + shared_group_lines(colorizer)).map { |line| colorizer.wrap(line, message_color) }
        end

        def formatted_backtrace(exception = @exception)
          @backtrace_formatter.format_backtrace(exception.backtrace, example.metadata) + formatted_cause(exception)
        end

        # The innermost cause; those in between rarely add anything.
        def formatted_cause(exception)
          return [] unless exception.cause

          cause = root_cause(exception)
          lines = CAUSE_HEADER.dup
          lines << "#{class_name_of(cause)}:" unless own_error?(cause)
          lines.concat(lines_of(message_of(cause)).map { |line| "  #{line}" })
          lines.concat(cause_backtrace(cause).map { |line| "  #{line}" })
        end

        def colorized_formatted_backtrace(colorizer = ConsoleCodes)
          formatted_backtrace.map { |line| colorizer.wrap("# #{line}", RSpec.configuration.detail_color) }
        end

        def fully_formatted(failure_number, colorizer = ConsoleCodes)
          "#{fully_formatted_lines(failure_number, colorizer).join("\n")}\n"
        end

        def fully_formatted_lines(failure_number, colorizer)
          lines = [
            (encoded(description) if description),
            @detail_formatter.call(example, colorizer),
            message_and_backtrace(colorizer),
            @extra_detail_formatter.call(failure_number, colorizer)
          ].flatten.compact

          ['', *indent(lines, failure_number)]
        end

        private

        # Private, but called by super_diff, which replaces the methods that print the message.
        attr_reader :message_color

        # The number hangs in the margin of the first line; the others align with its text.
        def indent(lines, failure_number)
          margin = ' ' * @indentation
          margin += "#{failure_number}) " if failure_number
          blank_margin = ' ' * margin.length

          lines.each_with_index.map do |line, index|
            next "#{margin}#{line}" if index.zero?

            line.empty? ? line : "#{blank_margin}#{line}"
          end
        end

        def message_and_backtrace(colorizer)
          (colorized_message_lines(colorizer) + colorized_formatted_backtrace(colorizer)).map do |line|
            RSpec::Support::EncodedString.new(line, Encoding::UTF_8)
          end
        end

        def failure_lines
          @failure_lines ||= begin
            failed = failed_source_lines
            message = exception_lines
            multiline = failed.size > 1 || message.size > 1
            separator = multiline && !message.first.to_s.empty? ? [''] : []
            [*failed, *separator, *message, *extra_failure_lines]
          end
        end

        def failed_source_lines
          lines = read_failed_lines
          return ["Failure/Error: #{lines.first.strip}"] if lines.one?

          indentation = SnippetExtractor.least_indentation_from(lines)
          ['Failure/Error:', *lines.map { |line| line.sub(/^#{indentation}/, '  ') }]
        end

        # Failed expectations are recognised by their message; naming their class is noise.
        def exception_lines
          lines = lines_of(message_of(exception)).map { |line| line.empty? ? line : "  #{line}" }
          own_error?(exception) ? lines : ["#{class_name_of(exception)}:", *lines]
        end

        # Set by extensions, for instance with the path of a screenshot.
        def extra_failure_lines
          lines = Array(example.metadata[:extra_failure_lines])
          return lines if lines.empty?

          lines = ['', *lines] unless lines.first == ''
          lines += [''] unless lines.last == ''
          lines
        end

        def shared_group_lines(colorizer)
          return [] if @skip_shared_group_trace

          example.metadata[:shared_group_inclusion_backtrace].map do |frame|
            colorizer.wrap(frame.description, RSpec.configuration.default_color)
          end
        end

        def read_failed_lines
          FailedLine.new(exception.backtrace).read
        end

        def root_cause(exception)
          seen = [exception]
          while (cause = seen.last.cause).is_a?(Exception) && !seen.include?(cause)
            seen << cause
          end
          seen.last
        end

        def cause_backtrace(cause)
          return [] if cause.backtrace.nil? || cause.backtrace.empty?

          lines = @backtrace_formatter.format_backtrace(cause.backtrace, example.metadata)
          RSpec.configuration.full_cause_backtrace ? lines : lines.first(1)
        end

        def class_name_of(exception)
          name = exception.class.name.to_s
          name.empty? ? '(anonymous error class)' : name
        end

        def own_error?(exception) = class_name_of(exception).include?('RSpec')

        # The message of a SyntaxError no longer contains the code; the detailed one does.
        def message_of(exception)
          (exception.is_a?(SyntaxError) ? exception.detailed_message : exception.message).to_s
        rescue Exception => e # rubocop:disable Lint/RescueException -- a broken error class must not stop the report
          "A #{exception.class} for which `exception.message.to_s` raises #{e.class}."
        end

        def lines_of(message) = encoded(message).split("\n")

        def encoded(string)
          RSpec::Support::EncodedString.new(string, Encoding.default_external)
        end
      end
    end
  end
end

require_relative '../multiple_exception_error'
require_relative 'exception_presenter/failed_line'
require_relative 'exception_presenter/factory'
