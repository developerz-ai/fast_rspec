# frozen_string_literal: true

module SimpleCov
  module Configuration
    # What the report is written with, and what is said about it.
    module Formatting
      FORMATS = { html: :HTMLFormatter, json: :JSONFormatter, simple: :SimpleFormatter,
                  baseline: :BaselineFormatter }.freeze
      # An argument left out, where nil and false mean something.
      UNSET = Object.new.freeze
      private_constant :FORMATS, :UNSET

      attr_writer :formatter, :print_error_status, :color, :source_in_json
      alias print_errors= print_error_status=

      # A formatter class or instance; false for no report at all.
      def formatter(formatter = UNSET)
        @formatter = formatter || nil unless formatter.equal?(UNSET)
        @formatter
      end

      def formatters(formatters = UNSET)
        return [formatter].compact if formatters.equal?(UNSET)

        self.formatters = formatters
      end

      def formatters=(formatters)
        formatters = Array(formatters || nil)
        @formatter = formatters.empty? ? nil : Formatter::MultiFormatter.new(formatters)
      end

      # `formats :html, :json`; classes and instances may stand among the names.
      def formats(*names)
        self.formatters = names.map { |name| named_format(name) } unless names.empty?
        formatters
      end

      # true, false, or :auto for a terminal.
      def color(value = UNSET)
        @color = value unless value.equal?(UNSET)
        defined?(@color) ? @color : :auto
      end

      # Whether violated limits are spelled out. The exit status is the same.
      def print_errors(value = UNSET)
        @print_error_status = value unless value.equal?(UNSET)
        defined?(@print_error_status) ? @print_error_status : true
      end

      def print_error_status
        Deprecation.replaced('print_error_status', '`SimpleCov.print_errors` (same value)')
        print_errors
      end

      # Whether coverage.json holds each file's source.
      def source_in_json(value = UNSET)
        @source_in_json = value unless value.equal?(UNSET)
        defined?(@source_in_json) ? @source_in_json : true
      end

      def nocov_token(token = nil)
        Deprecation.warn('`SimpleCov.nocov_token` and `SimpleCov.skip_token` are deprecated. ' \
                         'Replace with `# simplecov:disable` / `# simplecov:enable` block comments.')
        current_nocov_token(token)
      end
      alias skip_token nocov_token

      def current_nocov_token(token = nil)
        @nocov_token = token if token
        @nocov_token || 'nocov'
      end

      private

      def named_format(name)
        return name unless name.is_a?(Symbol)
        return Formatter.const_get(FORMATS.fetch(name)) if FORMATS.key?(name)

        raise ConfigurationError, "Unknown format #{name.inspect}. Built-in formats are :html, :json, :simple, " \
                                  'and :baseline; pass a formatter class or instance for anything else.'
      end
    end
  end
end
