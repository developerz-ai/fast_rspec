# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Output streams, formatters and the reporter that feeds them.
      module Reporting
        # Holds deprecations issued while the reporter itself is being created.
        class DeprecationReporterBuffer
          def initialize
            @calls = []
          end

          def deprecation(*args)
            @calls << args
          end

          def play_onto(reporter)
            @calls.each { |args| reporter.deprecation(*args) }
          end
        end

        def self.included(configuration)
          configuration.class_exec do
            add_setting :error_stream
            add_setting :silence_filter_announcements
            define_reader :deprecation_stream
            define_reader :output_stream
          end
        end

        def deprecation_stream=(value)
          if @reporter && !value.equal?(@deprecation_stream)
            warn "RSpec's reporter has already been initialized with #{deprecation_stream.inspect} as the " \
                 'deprecation stream, so your change to `deprecation_stream` will be ignored. You should configure ' \
                 'it earlier for it to take effect, or use the `--deprecation-out` CLI option. ' \
                 "(Called from #{CallerFilter.first_non_rspec_line})"
          else
            @deprecation_stream = value
          end
        end

        def output_stream=(value)
          if @reporter && !value.equal?(@output_stream)
            warn "RSpec's reporter has already been initialized with #{output_stream.inspect} as the output stream, " \
                 'so your change to `output_stream` will be ignored. You should configure it earlier for it to take ' \
                 "effect. (Called from #{CallerFilter.first_non_rspec_line})"
          else
            @output_stream = value
            output_wrapper.output = @output_stream
          end
        end

        def raise_errors_for_deprecations!
          self.deprecation_stream = Formatters::DeprecationFormatter::RaiseErrorStream.new
        end

        def add_formatter(formatter, output = output_wrapper)
          formatter_loader.add(formatter, output)
        end
        alias formatter= add_formatter

        def default_formatter = formatter_loader.default_formatter

        # Used only when no formatter was chosen.
        def default_formatter=(value)
          formatter_loader.default_formatter = value
        end

        def formatters = formatter_loader.formatters.dup

        def formatter_loader
          @formatter_loader ||= Formatters::Loader.new(Reporter.new(self))
        end

        # @private
        # While workers run, says which recorder stands in for the reporter.
        attr_writer :reporter_source

        def reporter
          return @reporter_source.call if @reporter_source

          @reporter_buffer || @reporter ||= create_reporter
        end

        # @private
        def reset_reporter
          @reporter = @formatter_loader = @output_wrapper = nil
        end

        private

        def initialize_reporting
          @deprecation_stream = $stderr
          @output_stream = $stdout
          @reporter = nil
          @reporter_buffer = nil
          @reporter_source = nil
        end

        def create_reporter
          @reporter_buffer = buffer = DeprecationReporterBuffer.new
          formatter_loader.prepare_default(output_wrapper, deprecation_stream)
          buffer.play_onto(formatter_loader.reporter)
          @reporter_buffer = nil
          formatter_loader.reporter
        end

        def output_wrapper = @output_wrapper ||= OutputWrapper.new(output_stream)
      end
    end
  end
end
