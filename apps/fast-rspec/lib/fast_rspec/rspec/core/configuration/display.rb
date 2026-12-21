# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Colors, backtraces and how much of a failure to show.
      module Display
        DEFAULT_PROFILE_COUNT = 10
        DEFAULT_COLORS = {
          success: :green, pending: :yellow, failure: :red, default: :white, fixed: :blue, detail: :cyan
        }.freeze
        PENDING_FAILURE_OUTPUTS = %i[full no_backtrace skip].freeze
        # @private
        DEFAULT_FORMATTER = ->(string) { string }

        def self.included(configuration)
          configuration.class_exec do
            DEFAULT_COLORS.each_key { |name| add_setting :"#{name}_color" }
            add_setting :tty
            add_setting :max_displayed_failure_line_count
            add_setting :full_cause_backtrace
            add_read_only_setting :pending_failure_output
            attr_writer :color, :color_mode, :profile_examples

            define_predicate :profile_examples
          end
        end

        def color
          value_for(:color) { @color }
        end

        # :automatic, :on or :off
        def color_mode
          value_for(:color_mode) { @color_mode }
        end

        def color_enabled?(output = output_stream)
          case color_mode
          when :on then true
          when :off then false
          else (output.respond_to?(:tty?) && output.tty?) || (color && tty?)
          end
        end

        def pending_failure_output=(mode)
          unless PENDING_FAILURE_OUTPUTS.include?(mode)
            raise ArgumentError, '`pending_failure_output` can be set to :full, :no_backtrace, or :skip'
          end

          @pending_failure_output = mode
        end

        def profile_examples
          count = value_for(:profile_examples) { @profile_examples }
          count && !count.is_a?(Integer) ? DEFAULT_PROFILE_COUNT : count
        end

        def full_backtrace? = @backtrace_formatter.full_backtrace?

        def full_backtrace=(value)
          @backtrace_formatter.full_backtrace = value
        end

        def backtrace_exclusion_patterns = @backtrace_formatter.exclusion_patterns

        def backtrace_exclusion_patterns=(patterns)
          @backtrace_formatter.exclusion_patterns = patterns
        end

        def backtrace_inclusion_patterns = @backtrace_formatter.inclusion_patterns

        def backtrace_inclusion_patterns=(patterns)
          @backtrace_formatter.inclusion_patterns = patterns
        end

        def filter_gems_from_backtrace(*gem_names)
          gem_names.each { |name| @backtrace_formatter.filter_gem(name) }
        end

        # A block that rewrites the descriptions of groups and examples.
        def format_docstrings(&block)
          @format_docstrings_block = block || DEFAULT_FORMATTER
        end

        # @private
        def format_docstrings_block = @format_docstrings_block ||= DEFAULT_FORMATTER

        private

        def initialize_display
          DEFAULT_COLORS.each { |name, color| instance_variable_set(:"@#{name}_color", color) }
          @color = false
          @color_mode = :automatic
          @tty = nil
          @max_displayed_failure_line_count = 10
          @full_cause_backtrace = false
          @pending_failure_output = :full
          @profile_examples = false
        end
      end
    end
  end
end
