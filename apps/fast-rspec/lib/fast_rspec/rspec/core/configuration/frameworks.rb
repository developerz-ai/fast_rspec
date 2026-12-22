# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Which mocking and assertion libraries examples use, and how much RSpec patches.
      module Frameworks
        MOCKING_ADAPTERS = { rspec: :RSpec, flexmock: :Flexmock, rr: :RR, mocha: :Mocha, nothing: :Null }.freeze

        attr_accessor :disable_monkey_patching

        def mock_framework
          mock_with_default if @mock_framework.nil?
          @mock_framework
        end

        def mock_framework=(framework)
          mock_with framework
        end

        def mock_with(framework)
          adapter = framework.is_a?(Module) ? framework : mocking_adapter(framework)
          unless framework_name(adapter) == framework_name(@mock_framework)
            assert_no_example_groups_defined(:mock_framework)
          end

          if block_given?
            assert_configurable(adapter, 'mock_with')
            yield adapter.configuration
          end

          @mock_framework = adapter
        end

        def expectation_frameworks
          expect_with_default if @expectation_frameworks.empty?
          @expectation_frameworks
        end

        def expectation_framework=(framework)
          expect_with framework
        end

        def expect_with(*frameworks)
          modules = frameworks.map { |framework| expectation_adapter(framework) }
          assert_no_example_groups_defined(:expect_with) if (modules - @expectation_frameworks).any?

          if block_given?
            assert_single_framework(modules)
            assert_configurable(modules.first, 'expect_with')
            yield modules.first.configuration
          end

          @expectation_frameworks.push(*modules)
        end

        def expose_dsl_globally? = DSL.exposed_globally?

        def expose_dsl_globally=(value)
          action = value ? :expose_globally! : :remove_globally!
          DSL.public_send(action)
          SharedExampleGroup::TopLevelDSL.public_send(action)
        end

        def disable_monkey_patching!
          self.expose_dsl_globally = false
          self.disable_monkey_patching = true
          disable_mocks_monkey_patching
          disable_expectations_monkey_patching
        end

        # @private
        def configure_mock_framework
          ExampleGroup.include(mock_framework)
          disable_mocks_monkey_patching if disable_monkey_patching
        end

        # @private
        def configure_expectation_framework
          expectation_frameworks.each { |framework| ExampleGroup.include(framework) }
          disable_expectations_monkey_patching if disable_monkey_patching
        end

        private

        def initialize_frameworks
          @mock_framework = nil
          @expectation_frameworks = []
          @disable_monkey_patching = false
        end

        # Either gem is optional: a project may use rspec-core alone.
        def mock_with_default
          mock_with :rspec
        rescue LoadError
          mock_with :nothing
        end

        def expect_with_default
          expect_with :rspec
        rescue LoadError
          expect_with Module.new
        end

        def mocking_adapter(framework)
          name = MOCKING_ADAPTERS.fetch(framework) do
            raise ArgumentError, "Unknown mocking framework: #{framework.inspect}. " \
                                 "Pass a module or one of #{MOCKING_ADAPTERS.keys.inspect}"
          end
          RSpec::Support.require_rspec_core "mocking_adapters/#{name.to_s.downcase}"
          MockingAdapters.const_get(name)
        end

        def expectation_adapter(framework)
          case framework
          when Module then framework
          when :rspec then rspec_matchers
          when :test_unit
            require 'rspec/core/test_unit_assertions_adapter'
            TestUnitAssertionsAdapter
          when :minitest
            require 'rspec/core/minitest_assertions_adapter'
            MinitestAssertionsAdapter
          else raise ArgumentError, "#{framework.inspect} is not supported"
          end
        end

        def rspec_matchers
          require 'rspec/expectations'
          # Lets aggregated failures collect errors raised around them, such as in hooks.
          ::RSpec::Expectations::MultipleExpectationsNotMetError.include(MultipleExceptionError::InterfaceTag)
          ::RSpec::Matchers
        end

        def framework_name(framework)
          framework.respond_to?(:framework_name) ? framework.framework_name : :unnamed
        end

        def assert_configurable(framework, option)
          return if framework.respond_to?(:configuration)

          raise "#{framework} must respond to `configuration` so that #{option} can yield it."
        end

        def assert_single_framework(modules)
          return if modules.size == 1

          raise 'expect_with only accepts a block with a single argument. ' \
                "Call expect_with #{modules.size} times, once with each argument, instead."
        end

        def assert_no_example_groups_defined(option)
          return if world.example_groups.empty?

          raise MustBeConfiguredBeforeExampleGroupsError,
                "RSpec's #{option} configuration option must be configured before any example groups are defined, " \
                'but you have already defined a group.'
        end

        def disable_mocks_monkey_patching
          return unless rspec_mocks_loaded?

          RSpec::Mocks.configuration.syntax = :expect
          RSpec::Mocks.configuration.patch_marshal_to_support_partial_doubles = false
        end

        def disable_expectations_monkey_patching
          RSpec::Expectations.configuration.syntax = :expect if rspec_expectations_loaded?
        end

        def rspec_mocks_loaded? = defined?(RSpec::Mocks.configuration)

        def rspec_expectations_loaded? = defined?(RSpec::Expectations.configuration)
      end
    end
  end
end
