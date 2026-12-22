# frozen_string_literal: true

require_relative 'option_parser'

module RSpec
  module Core
    # Collects options from the options files, the command line and SPEC_OPTS, in this order,
    # later ones winning, and applies them to the configuration.
    class ConfigurationOptions
      # Options that add up rather than replace each other.
      CUMULATIVE = %i[libs requires].freeze

      # Those that later code may still change; all others are forced.
      UNFORCED = %i[requires profile drb libs files_or_directories_to_run full_description full_backtrace tty].freeze

      # What must be applied first, in order: output settings before anything can print, paths
      # before the files looked up in them, and required files last so that they see the rest.
      APPLIED_FIRST = %i[deprecation_stream dry_run libs default_path only_failures files_or_directories_to_run
                         pattern exclude_pattern order requires].freeze

      attr_reader :options, :args

      def initialize(args)
        @args = args.dup
        organize_options
      end

      def configure(config)
        apply_options(config)
        configure_filter_manager(config.filter_manager)
        options[:formatters]&.each { |formatter| config.add_formatter(*formatter) }
      end

      # @private
      def configure_filter_manager(filter_manager)
        @filters.each { |command, filter| filter_manager.__send__(command, filter) }
      end

      private

      def organize_options
        sources = [*file_options, command_line_options, env_options]
        @filters = sources.flat_map { |source| extract_filters(source) }
        @options = sources.inject(libs: [], requires: []) do |merged, source|
          merged.merge(source) { |key, old, new| CUMULATIVE.include?(key) ? old + new : new }
        end
      end

      def extract_filters(source)
        { inclusion_filter: :include, exclusion_filter: :exclude }.filter_map do |key, command|
          [command, source.delete(key)] if source.key?(key)
        end
      end

      def apply_options(config)
        keys = options.keys - [:formatters]
        ((APPLIED_FIRST & keys) | keys).each do |key|
          if UNFORCED.include?(key)
            config.__send__(:"#{key}=", options[key])
          else
            config.force(key => options[key])
          end
        end
      end

      def file_options
        custom = command_line_options[:custom_options_file]
        (custom ? [custom] : [global_options_file, './.rspec', './.rspec-local']).map { |path| options_from(path) }
      end

      def command_line_options
        @command_line_options ||= Parser.parse(@args)
      end

      def env_options
        value = ENV.fetch('SPEC_OPTS', nil)
        value ? parse_without_files(split(value), "ENV['SPEC_OPTS']") : {}
      end

      def options_from(path)
        return {} unless path && File.exist?(path)

        args = evaluate(File.read(path)).split(/\n+/).grep_v(/\A\s*#/).flat_map { |line| split(line) }
        parse_without_files(args, path)
      end

      # ERB is not loaded for the usual file, which has no tags.
      def evaluate(text)
        return text unless text.include?('<%')

        require 'erb'
        ERB.new(text, trim_mode: '-').result(binding)
      end

      def split(line)
        return line.split unless line.match?(/["'\\]/)

        require 'shellwords'
        Shellwords.split(line)
      end

      # Only the command line can say which files to run.
      def parse_without_files(args, source)
        Parser.parse(args, source).except(:files_or_directories_to_run)
      end

      def global_options_file
        xdg_file = xdg_options_file
        xdg_file && File.exist?(xdg_file) ? xdg_file : home_options_file
      end

      def home_options_file
        File.join(File.expand_path('~'), '.rspec')
      rescue ArgumentError
        RSpec.warning 'Unable to find ~/.rspec because the HOME environment variable is not set'
        nil
      end

      def xdg_options_file
        File.join(File.expand_path(ENV.fetch('XDG_CONFIG_HOME', '~/.config')), 'rspec', 'options')
      rescue ArgumentError
        nil
      end
    end
  end
end
