# frozen_string_literal: true

require_relative 'deferred_inclusion'

module RSpec
  module Rails
    # Where the specs of each type live. Not frozen: suites add types of their own.
    DIRECTORY_MAPPINGS = { # rubocop:disable Style/MutableConstant
      channel: %w[spec channels],
      controller: %w[spec controllers],
      generator: %w[spec generator],
      helper: %w[spec helpers],
      job: %w[spec jobs],
      mailer: %w[spec mailers],
      model: %w[spec models],
      request: %w[spec (requests|integration|api)],
      routing: %w[spec routing],
      view: %w[spec views],
      feature: %w[spec features],
      system: %w[spec system],
      mailbox: %w[spec mailboxes]
    }

    # Teaches an RSpec configuration the Rails settings and spec types.
    module Configuration
      RAILS_GEMS = %w[actionmailer actionpack actionview activemodel activerecord activesupport activejob].freeze

      # The methods `RSpec.configure { |config| … }` gains besides plain settings.
      module Settings
        def render_views=(enabled)
          self.rendering_views = enabled
        end

        def render_views
          self.rendering_views = true
        end

        def render_views? = rendering_views?

        # An explicit `type:` wins over the directory. Each file is looked at once; its groups and
        # examples then cost a hash lookup.
        def infer_spec_type_from_file_location!
          types = Hash.new { |cache, path| cache[path] = Configuration.type_of(path) }
          define_derived_metadata do |metadata|
            next if metadata[:type]

            type = types[metadata[:file_path]]
            metadata[:type] = type if type
          end
        end

        def filter_rails_from_backtrace! = filter_gems_from_backtrace(*RAILS_GEMS)
      end

      class << self
        # Anywhere in the path: an engine's specs are some way down.
        def type_of(path)
          type, = DIRECTORY_MAPPINGS.find { |_type, parts| path.match?(Regexp.new([*parts, nil].join('[/\\\\]'))) }
          type
        end

        def add_settings(config)
          config.add_setting :infer_base_class_for_anonymous_controllers, default: true
          config.add_setting :use_active_record, default: true
          config.add_setting :use_transactional_fixtures, alias_with: :use_transactional_examples
          config.add_setting :use_instantiated_fixtures
          config.add_setting :global_fixtures
          config.add_setting :fixture_paths
          config.add_setting :file_fixture_path, default: 'spec/fixtures/files'
          config.add_setting :rendering_views, default: false
          # `config.extend` is RSpec's, for example groups.
          config.singleton_class.include(Settings)
        end

        def exclude_from_backtrace(config)
          config.backtrace_exclusion_patterns.push(%r{vendor/}, %r{lib/rspec/rails}, %r{lib/fast_rspec/rspec/rails})
        end

        def add_example_groups(config)
          config.include GroupDefaults
          config.include FixtureFileUploadSupport
          config.include Matchers
          example_groups.each do |type, name|
            mixin = DeferredInclusion.new { [Rails.const_get(name), *controller_testing(type)] }
            config.include mixin, type: type
          end
        end

        # As Rails does it for its own tests: the query cache works as in a request, and so does all that the app hooks
        # into its executor. Appended, which for `around` means outside of every other hook.
        def run_in_executor(config)
          config.hooks.register(:append, :around, :example) do |example|
            if Configuration.executor_around_test_case?
              Configuration.nest_contexts
              ::Rails.application.executor.perform { example.run }
            else
              example.run
            end
          end
        end

        # What an example has set in `Current` is there again after a job or a request in it. Rails sees to that once
        # its own test case is loaded, which here may never be.
        def nest_contexts
          contexts = ::ActiveSupport::ExecutionContext
          contexts.nestable = true if contexts.respond_to?(:nestable=)
        end

        # Where the project says so itself. Upstream goes by the value alone, which `load_defaults` has switched on
        # since 7.0. In suites from before rspec-rails 8.1.1 examples fail by that: they ask the database twice, and
        # get the first answer again.
        def executor_around_test_case?
          application = ::Rails.application
          return false unless application && application.config.active_support.executor_around_test_case

          @asks_for_executor = asks_for_executor?(application.root) if @asks_for_executor.nil?
          @asks_for_executor
        end

        # The queue adapter, sent mail, the clock and Capybara's sessions belong to the whole
        # process, so where workers are threads (JRuby, TruffleRuby) specs of a Rails app run
        # one after another. `exclusive: false` tells of groups that can take company.
        def run_alone_on_threads(config)
          return unless FastRspec.configuration.pool == :thread # derived metadata costs every example

          config.define_derived_metadata { |metadata| metadata[:exclusive] = true unless metadata.key?(:exclusive) }
        end

        private

        def asks_for_executor?(root)
          Dir.glob('config/{application,environments/test,initializers/**/*}.rb', base: root).any? do |file|
            File.binread(File.join(root, file)).match?(/^[^#\n]*\bexecutor_around_test_case\b/)
          end
        end

        # The spec types this app can have, by the module that makes them up.
        def example_groups
          groups = {
            controller: :ControllerExampleGroup, helper: :HelperExampleGroup, model: :ModelExampleGroup,
            request: :RequestExampleGroup, routing: :RoutingExampleGroup, view: :ViewExampleGroup,
            feature: :FeatureExampleGroup, system: :SystemExampleGroup
          }
          groups[:mailer] = :MailerExampleGroup if FeatureCheck.has_action_mailer?
          groups[:job] = :JobExampleGroup if FeatureCheck.has_active_job?
          groups[:channel] = :ChannelExampleGroup if FeatureCheck.has_action_cable_testing?
          groups[:mailbox] = :MailboxExampleGroup if FeatureCheck.has_action_mailbox?
          groups
        end

        # rails-controller-testing: `assigns` and `assert_template`.
        def controller_testing(type)
          return [] unless defined?(::Rails::Controller::Testing) && %i[controller view request].include?(type)

          testing = ::Rails::Controller::Testing
          [testing::TestProcess, testing::TemplateAssertions, testing::Integration]
        end
      end
    end

    def self.initialize_configuration(config)
      Configuration.exclude_from_backtrace(config)
      Configuration.add_settings(config)
      Configuration.add_example_groups(config)
      Configuration.run_in_executor(config)
      Configuration.run_alone_on_threads(config)
      return unless FeatureCheck.has_action_mailer?

      # Until something uses a mailer there is nothing to clear, nor a reason to load them.
      config.after { ::ActionMailer::Base.deliveries.clear unless ::ActionMailer.autoload?(:Base) }
    end

    initialize_configuration(RSpec.configuration)
  end
end
