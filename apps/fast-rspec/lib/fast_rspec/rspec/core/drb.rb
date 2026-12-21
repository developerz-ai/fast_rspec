# frozen_string_literal: true

require 'drb/drb'

module RSpec
  module Core
    # Runs the suite in a DRb server that has the application loaded, such as Spork.
    class DRbRunner
      DEFAULT_PORT = 8989

      def initialize(options, configuration = RSpec.configuration)
        @options = options
        @configuration = configuration
      end

      def drb_port
        @options.options[:drb_port] || ENV['RSPEC_DRB'] || DEFAULT_PORT
      end

      def run(err, out)
        start_local_service # the server writes to our streams
        server = DRbObject.new_with_uri("druby://127.0.0.1:#{drb_port}")
        server.run(drb_argv, err, out)
      end

      def drb_argv
        @drb_argv ||= begin
          @options.configure_filter_manager(@configuration.filter_manager)
          DRbOptions.new(@options.options, @configuration.filter_manager).options
        end
      end

      private

      def start_local_service
        DRb.start_service('druby://localhost:0')
      rescue SocketError, Errno::EADDRNOTAVAIL
        DRb.start_service('druby://:0')
      end
    end

    # Writes parsed options, including those from files, back as arguments for the server.
    class DRbOptions
      SWITCHES = { color: '--color', force_color: '--force-color', no_color: '--no-color',
                   profile_examples: '--profile', full_backtrace: '--backtrace', tty: '--tty',
                   fail_fast: '--fail-fast' }.freeze
      VALUES = { custom_options_file: '--options', order: '--order', failure_exit_code: '--failure-exit-code',
                 error_exit_code: '--error-exit-code' }.freeze
      # Always present, and always applied by the server too.
      CONDITIONAL_FILTERS = %i[if unless].freeze

      def initialize(submitted_options, filter_manager)
        @submitted = submitted_options
        @filter_manager = filter_manager
      end

      def options
        [*switches, *values, *descriptions,
         *tags(@filter_manager.inclusions, ''), *tags(@filter_manager.exclusions, '~'),
         *formatters, *paths(:libs, '-I'), *paths(:requires, '--require'),
         *@submitted[:files_or_directories_to_run]]
      end

      private

      def switches
        mode = @submitted[:color_mode]
        given = @submitted.merge(force_color: mode == :on, no_color: mode == :off)
        SWITCHES.filter_map { |key, switch| switch if given[key] }
      end

      def values
        VALUES.flat_map { |key, option| @submitted[key] ? [option, @submitted[key].to_s] : [] }
      end

      def descriptions
        Array(@submitted[:full_description]).flat_map { |regexp| ['--example', regexp.source.delete('\\')] }
      end

      def tags(rules, prefix)
        rules.rules.except(*CONDITIONAL_FILTERS).flat_map do |key, value|
          ['--tag', "#{prefix}#{key}#{":#{value}" if value.is_a?(String)}"]
        end
      end

      def formatters
        Array(@submitted[:formatters]).flat_map do |name, file|
          file ? ['--format', name, '--out', file] : ['--format', name]
        end
      end

      def paths(key, option)
        Array(@submitted[key]).flat_map { |path| [option, path] }
      end
    end
  end
end
