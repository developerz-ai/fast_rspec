# frozen_string_literal: true

require 'fast_rspec/rspec/support/directory_maker'

module RSpec
  module Core
    module Formatters
      # Creates formatters by name or class and subscribes them to the reporter.
      class Loader
        BUILT_IN = {
          %w[p progress] => :ProgressFormatter, %w[d doc documentation] => :DocumentationFormatter,
          %w[h html] => :HtmlFormatter, %w[j json] => :JsonFormatter, %w[f failures] => :FailureListFormatter,
          %w[bisect-drb] => :BisectDRbFormatter
        }.flat_map { |names, constant| names.map { |name| [name, constant] } }.to_h.freeze

        attr_reader :formatters, :reporter
        attr_accessor :default_formatter

        # Registered classes and their notifications.
        def self.formatters = @formatters ||= {}

        def self.notifications_for(formatter_class)
          formatter_class.ancestors.flat_map { |ancestor| formatters.fetch(ancestor, []) }.uniq
        end

        def initialize(reporter)
          @formatters = []
          @reporter = reporter
          @default_formatter = 'progress'
        end

        def prepare_default(output_stream, deprecation_stream)
          reporter.prepare_default(self, output_stream, deprecation_stream)
        end

        # Fills in for whatever the chosen formatters leave unhandled.
        def setup_default(output_stream, deprecation_stream)
          add default_formatter, output_stream if @formatters.empty?
          add DeprecationFormatter, deprecation_stream, output_stream unless @formatters.any?(DeprecationFormatter)
          add FallbackMessageFormatter, output_stream unless handled?(:message)
          return if !RSpec.configuration.profile_examples? || handled?(:dump_profile)

          add ProfileFormatter, output_stream
        end

        # Accepts a name, a class or an instance; outputs may be streams or paths.
        def add(formatter_to_use, *paths)
          if Loader.formatters.key?(formatter_to_use.class)
            return register(formatter_to_use, Loader.notifications_for(formatter_to_use.class))
          end

          formatter_class = find_formatter(formatter_to_use)
          args = paths.map { |path| path.respond_to?(:puts) ? path : open_stream(path) }

          if Loader.formatters[formatter_class]
            register(formatter_class.new(*args), Loader.notifications_for(formatter_class))
          elsif defined?(RSpec::LegacyFormatters)
            formatter = RSpec::LegacyFormatters.load_formatter(formatter_class, *args)
            register(formatter, formatter.notifications)
          else
            warn_about_legacy_formatter(formatter_class)
          end
        end

        private

        def register(formatter, notifications)
          return if duplicate?(formatter)

          @reporter.register_listener(formatter, *notifications)
          @formatters << formatter
          formatter
        end

        def duplicate?(added)
          @formatters.any? do |formatter|
            formatter.instance_of?(added.class) && same_output?(formatter, added)
          end
        end

        def same_output?(one, other)
          return true unless one.respond_to?(:output) && other.respond_to?(:output)

          one.output == other.output
        end

        def handled?(notification) = @reporter.registered_listeners(notification).any?

        def find_formatter(formatter_to_use)
          built_in = BUILT_IN[formatter_to_use.to_s]
          return Formatters.const_get(built_in) if built_in

          custom_formatter(formatter_to_use) ||
            raise(ArgumentError, "Formatter '#{formatter_to_use}' unknown - " \
                                 "maybe you meant 'documentation' or 'progress'?.")
        end

        def custom_formatter(reference)
          return reference if reference.is_a?(Class)
          return unless reference.is_a?(String) && reference.match?(/\A[A-Z][a-zA-Z0-9_:]*\z/)

          begin
            Object.const_get(reference)
          rescue NameError
            require(path_for(reference)) ? retry : raise
          end
        end

        # "RSpec::MyFormatter" is expected in "rspec/my_formatter".
        def path_for(constant_name)
          path = constant_name.gsub('::', '/')
                              .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
                              .gsub(/([a-z\d])([A-Z])/, '\1_\2')
                              .tr('-', '_').downcase
          path.sub(%r{(^|/)r_spec($|/)}, '\1rspec\2')
        end

        def open_stream(path_or_wrapper)
          if path_or_wrapper.is_a?(OutputWrapper)
            path_or_wrapper.output = open_stream(path_or_wrapper.output)
            return path_or_wrapper
          end

          RSpec::Support::DirectoryMaker.mkdir_p(File.dirname(path_or_wrapper))
          File.new(path_or_wrapper, 'w')
        end

        def warn_about_legacy_formatter(formatter_class)
          RSpec.warn_deprecation <<~WARNING.chomp.tr("\n", ' ')

            The #{formatter_class} formatter uses the deprecated formatter
            interface not supported directly by RSpec 3.

            To continue to use this formatter you must install the
            `rspec-legacy_formatters` gem, which provides support
            for legacy formatters or upgrade the formatter to a
            compatible version.

            Formatter added at: #{::RSpec::CallerFilter.first_non_rspec_line}
          WARNING
        end
      end
    end
  end
end
