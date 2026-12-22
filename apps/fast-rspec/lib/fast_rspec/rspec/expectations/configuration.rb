# frozen_string_literal: true

require 'fast_rspec/rspec/expectations/syntax'

module RSpec
  module Expectations
    # `RSpec.configure { |c| c.expect_with(:rspec) { |expectations| ... } }`
    class Configuration
      FALSE_POSITIVE_BEHAVIOURS = {
        warn: ->(message) { RSpec.warning(message) },
        raise: ->(message) { raise ArgumentError, message },
        nothing: ->(_message) { true }
      }.freeze

      # Used when rspec-core is not around to filter backtraces.
      module NullBacktraceFormatter
        def self.format_backtrace(backtrace) = backtrace
      end

      attr_reader :on_potential_false_positives, :strict_predicate_matchers
      attr_writer :backtrace_formatter, :include_chain_clauses_in_custom_matcher_descriptions, :color

      def initialize
        @on_potential_false_positives = :warn
        @strict_predicate_matchers = false
        @include_chain_clauses_in_custom_matcher_descriptions = false
        @color = false
        @backtrace_formatter = nil
      end

      def syntax=(values)
        values = Array(values)
        values.include?(:expect) ? Syntax.enable_expect : Syntax.disable_expect
        values.include?(:should) ? Syntax.enable_should : Syntax.disable_should
      end

      def syntax
        [(:should if Syntax.should_enabled?), (:expect if Syntax.expect_enabled?)].compact
      end

      def reset_syntaxes_to_default
        self.syntax = %i[should expect]
        Syntax.warn_about_should!
      end

      def add_should_and_should_not_to(*modules)
        modules.each { |mod| Syntax.enable_should(mod) }
      end

      def max_formatted_output_length=(length)
        Support::ObjectFormatter.default_instance.max_formatted_output_length = length
      end

      # rspec-core decides when it is loaded; `color=` is for standalone use.
      def color?
        ::RSpec.respond_to?(:configuration) ? ::RSpec.configuration.color_enabled? : @color
      end

      def backtrace_formatter
        @backtrace_formatter ||=
          if defined?(::RSpec.configuration.backtrace_formatter)
            ::RSpec.configuration.backtrace_formatter
          else
            NullBacktraceFormatter
          end
      end

      def include_chain_clauses_in_custom_matcher_descriptions?
        @include_chain_clauses_in_custom_matcher_descriptions
      end

      def on_potential_false_positives=(behavior)
        unless FALSE_POSITIVE_BEHAVIOURS.key?(behavior)
          raise ArgumentError, "Supported values are: #{FALSE_POSITIVE_BEHAVIOURS.keys}"
        end

        @on_potential_false_positives = behavior
      end

      def warn_about_potential_false_positives=(boolean)
        if boolean
          self.on_potential_false_positives = :warn
        elsif warn_about_potential_false_positives?
          self.on_potential_false_positives = :nothing
        end
      end

      def warn_about_potential_false_positives? = on_potential_false_positives == :warn

      def false_positives_handler = FALSE_POSITIVE_BEHAVIOURS.fetch(on_potential_false_positives)

      def strict_predicate_matchers=(value)
        raise ArgumentError, 'Pass `true` or `false`' unless [true, false].include?(value)

        @strict_predicate_matchers = value
      end

      def strict_predicate_matchers? = strict_predicate_matchers
    end

    def self.configuration = @configuration ||= Configuration.new

    configuration.reset_syntaxes_to_default
  end
end
