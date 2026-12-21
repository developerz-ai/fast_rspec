# frozen_string_literal: true

require 'fast_rspec/rspec/support/warnings'

module RSpec
  module Core
    # Routes deprecations to the reporter and points warnings at the spec that caused them.
    module Warnings
      def deprecate(deprecated, data = {})
        report_deprecation({ deprecated: deprecated, call_site: CallerFilter.first_non_rspec_line }.merge(data))
      end

      def warn_deprecation(message, opts = {})
        report_deprecation({ message: message }.merge(opts))
      end

      def warn_with(message, options = {})
        message = message_with_spec_location(message) if options[:use_spec_location_as_call_site]
        super
      end

      private

      def report_deprecation(data)
        RSpec.configuration.reporter.deprecation(data)
      end

      def message_with_spec_location(message)
        message += '.' unless message.end_with?('.')
        example = RSpec.current_example
        return message unless example

        "#{message} Warning generated from spec at `#{example.location}`."
      end
    end
  end
end
