# frozen_string_literal: true

module RSpec
  module Rails
    # Transactional examples and fixtures, by Rails' own ActiveRecord::TestFixtures.
    module FixtureSupport
      extend ActiveSupport::Concern
      include SetupAndTeardownAdapter
      include MinitestLifecycleAdapter
      include MinitestAssertionAdapter

      if defined?(::ActiveRecord::TestFixtures)
        include ::ActiveRecord::TestFixtures

        included { extend FixtureAccessors }

        def self.configure(group)
          config = RSpec.configuration
          GroupDefaults.assign(group, :fixture_paths, config.fixture_paths)
          GroupDefaults.assign(group, :use_transactional_tests, config.use_transactional_fixtures)
          GroupDefaults.assign(group, :use_instantiated_fixtures, config.use_instantiated_fixtures)
          group.fixtures(config.global_fixtures) if config.global_fixtures
        end

        # `uses_transaction` lists examples by description: they have no method name.
        def run_in_transaction?
          use_transactional_tests && !self.class.uses_transaction?(RSpec.current_example&.description)
        end

        # Fixtures load per example, so an accessor called in before(:context) has nothing to
        # return; it says so.
        module FixtureAccessors
          def fixtures(*)
            super.tap { fixture_sets.each { |accessor, set| define_fixture_accessor(accessor, set) } }
          end

          private

          def define_fixture_accessor(accessor, set)
            define_method(accessor) do |*names, **options, &block|
              if RSpec.current_scope == :before_context_hook
                RSpec.warn_with('Calling fixture method in before :context ')
              else
                access_fixture(set, *names, **options, &block)
              end
            end
          end
        end
      else
        def self.configure(_group) = nil
      end
    end
  end
end
