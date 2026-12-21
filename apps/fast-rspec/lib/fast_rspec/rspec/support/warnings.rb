# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/caller_filter'

module RSpec
  module Support
    # rspec-core replaces the two deprecation methods with ones that go through its reporter.
    module Warnings
      def deprecate(deprecated, options = {})
        warn_with("DEPRECATION: #{deprecated} is deprecated.", options)
      end

      def warn_deprecation(message, options = {})
        warn_with("DEPRECATION: \n #{message}", options)
      end

      def warning(text, options = {})
        warn_with("WARNING: #{text}.", options)
      end

      def warn_with(message, options = {})
        call_site = options.fetch(:call_site) { CallerFilter.first_non_rspec_line }
        text = message.to_s
        text += " Use #{options[:replacement]} instead." if options[:replacement]
        text += " Called from #{call_site}." if call_site
        Support.warning_notifier.call(text)
      end
    end
  end

  extend Support::Warnings
end
