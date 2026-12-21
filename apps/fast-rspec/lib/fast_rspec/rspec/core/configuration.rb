# frozen_string_literal: true

require_relative 'configuration/settings'
require_relative 'configuration/display'
require_relative 'configuration/frameworks'
require_relative 'configuration/reporting'
require_relative 'configuration/spec_files'
require_relative 'configuration/example_statuses'
require_relative 'configuration/filtering'
require_relative 'configuration/modules'
require_relative 'configuration/derived_metadata'
require_relative 'configuration/hook_registration'

module RSpec
  module Core
    # What `RSpec.configure` yields. Options given on the command line are `force`d: they win
    # over whatever the project's files set later.
    class Configuration
      class MustBeConfiguredBeforeExampleGroupsError < StandardError; end

      include Hooks
      extend Settings
      include Display
      include Frameworks
      include Reporting
      include SpecFiles
      include ExampleStatuses
      include Filtering
      include Modules
      include DerivedMetadata
      include HookRegistration

      add_setting :drb
      add_setting :drb_port
      add_setting :dry_run
      add_setting :failure_exit_code
      add_setting :error_exit_code
      add_setting :fail_if_no_examples
      add_setting :start_time
      add_setting :threadsafe

      attr_accessor :world
      attr_reader :backtrace_formatter, :ordering_manager, :bisect_runner

      %i[seed seed= order= seed_used? ordering_registry].each do |name|
        define_method(name) { |*args| ordering_manager.__send__(name, *args) }
      end

      def initialize
        @start_time = $_rspec_core_load_started_at # rubocop:disable Style/GlobalVars -- set in core.rb
        @preferred_options = {}
        @world = World::Null
        @failure_exit_code = 1
        @error_exit_code = nil
        @fail_if_no_examples = false
        @threadsafe = true
        @bisect_runner = RSpec::Support::RubyFeatures.fork_supported? ? :fork : :shell
        @backtrace_formatter = BacktraceFormatter.new
        @ordering_manager = Ordering::ConfigurationManager.new
        initialize_display
        initialize_frameworks
        initialize_reporting
        initialize_spec_files
        initialize_filtering
        initialize_modules
        initialize_derived_metadata
        initialize_hooks
      end

      # @private
      def force(hash)
        ordering_manager.force(hash)
        @preferred_options.merge!(hash)
        forget_example_statuses if hash.key?(:example_status_persistence_file_path)
      end

      # @private
      def reset
        @spec_files_loaded = false
        reset_reporter
      end

      def add_setting(name, opts = {})
        default = opts.delete(:default)
        singleton_class.class_exec { add_setting(name, opts) }
        __send__(:"#{name}=", default) if default
      end

      def register_ordering(...)
        ordering_manager.register_ordering(...)
      end

      def fail_fast
        value_for(:fail_fast) { @fail_fast }
      end

      # true, false, nil, or the number of failures to stop after.
      def fail_fast=(value)
        @fail_fast = case value
                     when true, 'true' then true
                     when false, 'false', 0 then false
                     when nil then nil
                     else failure_limit_from(value)
                     end
      end

      def warnings=(value)
        $VERBOSE = value ? true : false
      end

      def warnings?
        $VERBOSE
      end

      RAISE_ERROR_WARNING_NOTIFIER = ->(message) { raise message }

      def raise_on_warning=(value)
        RSpec::Support.warning_notifier =
          value ? RAISE_ERROR_WARNING_NOTIFIER : RSpec::Support::DEFAULT_WARNING_NOTIFIER
      end

      def treat_symbols_as_metadata_keys_with_true_values=(_value)
        name = 'RSpec::Core::Configuration#treat_symbols_as_metadata_keys_with_true_values='
        RSpec.deprecate(
          name, message: "#{name} is deprecated, it is now set to true as default and " \
                         'setting it to false has no effect.'
        )
      end

      def bisect_runner=(value)
        if @bisect_runner_class && value != @bisect_runner
          raise "`config.bisect_runner = #{value.inspect}` can no longer take effect as the " \
                "#{@bisect_runner.inspect} bisect runnner is already in use. This config setting must be set in a " \
                'file loaded by a `--require` option (passed at the CLI or in a `.rspec` file) for it to have any ' \
                'effect.'
        end

        @bisect_runner = value
      end

      # @private
      def bisect_runner_class
        @bisect_runner_class ||= case bisect_runner
                                 when :fork then load_bisect_runner('fork_runner', :ForkRunner)
                                 when :shell then load_bisect_runner('shell_runner', :ShellRunner)
                                 else
                                   raise "Unsupported value for `bisect_runner` (#{bisect_runner.inspect}). " \
                                         'Only `:fork` and `:shell` are supported.'
                                 end
      end

      private

      def value_for(key, &)
        @preferred_options.fetch(key, &)
      end

      def load_bisect_runner(file, name)
        RSpec::Support.require_rspec_core "bisect/#{file}"
        Bisect.const_get(name)
      end

      def failure_limit_from(value)
        return value.to_i unless value.to_i.zero?

        RSpec.warning "Cannot set `RSpec.configuration.fail_fast` to `#{value.inspect}`. " \
                      'Only `true`, `false`, `nil` and integers are valid values.'
        true
      end
    end
  end
end
