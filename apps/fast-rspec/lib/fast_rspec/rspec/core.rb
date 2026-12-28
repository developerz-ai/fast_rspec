# frozen_string_literal: true

# Before anything else, for "files took … to load".
$_rspec_core_load_started_at = Time.now # rubocop:disable Style/GlobalVars -- upstream's name

require 'rbconfig'
require 'fast_rspec/base'
require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/caller_filter'
require 'fast_rspec/rspec/support/ruby_features'
require 'fast_rspec/rspec/core/stdlib'

RSpec::Support.define_optimized_require_for_rspec(:core) { |file| require "fast_rspec/rspec/#{file}" }

module RSpec
  module Core
    autoload :ExampleStatusPersister, 'fast_rspec/rspec/core/example_status_persister'
    autoload :Profiler,               'fast_rspec/rspec/core/profiler'
    autoload :DidYouMean,             'fast_rspec/rspec/core/did_you_mean'
    autoload :Invocations,            'fast_rspec/rspec/core/invocations'
    autoload :ProjectInitializer,     'fast_rspec/rspec/core/project_initializer'
    autoload :MultipleExceptionError, 'fast_rspec/rspec/core/multiple_exception_error'
    autoload :DeprecationError,       'fast_rspec/rspec/core/formatters/deprecation_formatter'

    # @private
    def self.path_to_executable
      @path_to_executable ||= File.expand_path('../../../exe/rspec', __dir__)
    end
  end
end

%w[
  version time warnings set flat_map filter_manager dsl notifications reporter
  hooks memoized_helpers metadata metadata_filter pending formatters ordering
  world backtrace_formatter ruby_project output_wrapper configuration option_parser configuration_options runner
  example shared_example_group example_group
].each { |file| require "fast_rspec/rspec/core/#{file}" }

# The namespace of the framework. `RSpec.describe` defines a group, `RSpec.configure` yields
# the configuration.
module RSpec # rubocop:disable Style/OneClassPerFile -- the parts above have to load in between
  autoload :SharedContext, 'fast_rspec/rspec/core/shared_context'

  # Loaded on first use, as a project may use rspec-core without them.
  MODULES_TO_AUTOLOAD = {
    Matchers: 'rspec/expectations', Expectations: 'rspec/expectations', Mocks: 'rspec/mocks'
  } # rubocop:disable Style/MutableConstant -- users clear it to keep the libraries unloaded

  extend Core::Warnings

  class << self
    attr_writer :configuration, :world

    def configuration
      @configuration ||= Core::Configuration.new
    end

    def configure
      yield configuration if block_given?
    end

    # @private
    def world
      @world ||= Core::World.new
    end

    # Forgets all configuration and everything defined.
    def reset
      ExampleGroups.remove_all_constants
      @world = nil
      @configuration = nil
    end

    # Forgets the examples but keeps the configuration, to run several suites in one process.
    def clear_examples
      world.reset
      configuration.reset_reporter
      configuration.start_time = Core::Time.now
      configuration.reset_filters
    end

    # The example running in this thread, nil outside of examples.
    def current_example
      Support.thread_local_data[:current_example]
    end

    # @private
    def current_example=(example)
      Support.thread_local_data[:current_example] = example
    end

    # :suite, :example, or the kind of hook running, such as :before_context_hook.
    def current_scope
      Support.thread_local_data[:current_scope]
    end

    # @private
    def current_scope=(scope)
      Support.thread_local_data[:current_scope] = scope
    end

    # @private
    def const_missing(name)
      require MODULES_TO_AUTOLOAD.fetch(name) { return super }
      const_defined?(name, false) ? const_get(name) : super
    end
  end

  self.current_scope = :suite

  Core::DSL.expose_globally!
  Core::SharedExampleGroup::TopLevelDSL.expose_globally!
end
