# frozen_string_literal: true

module FastRspec
  module Batteries
    module FactoryBot
      # Zero-config factory_bot: definitions found when needed, `build`/`create` available in every test,
      # factories compiled once before the workers fork. Sequences are not offset per worker:
      # each worker has its own database, and tests may assert on exact values.
      module Wiring
        DEFINITION_PATHS = %w[factories test/factories spec/factories].freeze
        private_constant :DEFINITION_PATHS

        module_function

        def applies?
          loaded? || DEFINITION_PATHS.any? { |path| Dir.exist?(path) || File.file?("#{path}.rb") }
        end

        # Loading definitions a second time raises, so existing ones mean hands off.
        def configured_by_user? = loaded? && ::FactoryBot.factories.any?

        def install!
          load_library
          load_definitions
          Runner::Hooks.on(:before_fork, :factory_bot) { precompile }
          # Threads boot one by one. Later, one could look up a trait while another loads its file.
          Runner::Hooks.on(:worker_boot, :factory_bot) do
            ::FactoryBot::Internal.load_definitions_on_demand if Thread.current != Thread.main
          end
        end

        # Before any file of the suite loads: its own `create` helper, or `let(:build)`, comes
        # later and wins, as it does over an `include` in a spec_helper.
        def include_syntax(frontend)
          require 'fast_rspec/batteries/factory_bot'
          helpers = FastRspec::Wiring::OptionalHelpers
          syntax = ::FactoryBot::Syntax::Methods
          optional = helpers.of(syntax)
          # A strategy that the suite registers brings methods of its own.
          syntax.define_singleton_method(:method_added) { |name| helpers.add(optional, instance_method(name)) }
          return ::RSpec.configuration.include(optional) if frontend == :rspec

          ::Minitest::Test.include(optional)
        end

        def load_library
          if Detect.rails?
            require 'fast_rspec/batteries/factory_bot_rails' unless defined?(::FactoryBotRails::Railtie)
          else
            require 'fast_rspec/batteries/factory_bot' unless loaded?
          end
        end

        # In a Rails app that is still booting the railtie loads them, once the models are there.
        def load_definitions
          ::FactoryBot::Internal.definitions_on_demand = true unless configured_by_user?
        end

        # A factory that cannot compile fails the tests that use it, not the whole run.
        def precompile
          ::FactoryBot.factories.each do |factory|
            factory.compile
          rescue StandardError, LoadError => e
            warn "fast_rspec: factory #{factory.name} not precompiled: #{e.message}" if ENV['FAST_RSPEC_DEBUG'] == '1'
          end
        end

        def loaded? = !defined?(::FactoryBot).nil? && !Object.autoload?(:FactoryBot)

        private_class_method :load_library, :load_definitions, :precompile, :loaded?
      end
    end
  end
end
