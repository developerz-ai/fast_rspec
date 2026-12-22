# frozen_string_literal: true

require_relative 'support'

module FactoryBotTests
  class LoadingTest < Case
    parallelize_me!

    # Every require path of factory_bot 6.7.0 that does not need another gem.
    UPSTREAM_PATHS = %w[
      factory_bot factory_bot/aliases factory_bot/attribute factory_bot/attribute/association
      factory_bot/attribute/dynamic factory_bot/attribute/sequence factory_bot/attribute_assigner
      factory_bot/attribute_list factory_bot/callback factory_bot/callbacks_observer factory_bot/configuration
      factory_bot/declaration factory_bot/declaration/association factory_bot/declaration/dynamic
      factory_bot/declaration/implicit factory_bot/declaration_list factory_bot/decorator
      factory_bot/decorator/attribute_hash factory_bot/decorator/disallows_duplicates_registry
      factory_bot/decorator/invocation_tracker factory_bot/decorator/new_constructor factory_bot/definition
      factory_bot/definition_hierarchy factory_bot/definition_proxy factory_bot/enum factory_bot/errors
      factory_bot/evaluation factory_bot/evaluator factory_bot/evaluator_class_definer factory_bot/factory
      factory_bot/factory_runner factory_bot/find_definitions factory_bot/internal factory_bot/linter
      factory_bot/null_factory factory_bot/null_object factory_bot/registry factory_bot/reload factory_bot/sequence
      factory_bot/strategy factory_bot/strategy/attributes_for factory_bot/strategy/build
      factory_bot/strategy/create factory_bot/strategy/null factory_bot/strategy/stub
      factory_bot/strategy_syntax_method_registrar factory_bot/syntax factory_bot/syntax/default
      factory_bot/syntax/methods factory_bot/syntax_runner factory_bot/trait factory_bot/uri_manager
      factory_bot/version
    ].freeze

    def test_every_upstream_path_loads_ours_and_nothing_else
      script = <<~RUBY
        #{UPSTREAM_PATHS.inspect}.each { |path| require path }
        [FactoryBot::Linter, FactoryBot::Enum, FactoryBot::Deprecation]
        foreign = $LOADED_FEATURES.grep(/factory_bot|active_support/).reject { |file| file.start_with?(#{ROOT.inspect}) }
        puts FactoryBot::VERSION, foreign
      RUBY

      assert_equal '6.7.0', ruby(script)
    end

    def test_loads_without_warnings
      assert_equal '', ruby("require 'factory_bot'; FactoryBot.define { factory(:x) { trait(:y) { z { 1 } } } }", '-w')
    end

    def test_naming_without_active_support
      script = <<~RUBY
        require 'fast_rspec/batteries/factory_bot'
        module Admin; class HTTPUser; end; end
        class Admin_Settings_1; end
        naming = FactoryBot::Naming
        p naming.underscore('Admin::HTTPUser'), naming.camelize('admin/user_role'), naming.pluralize('status'),
          naming.pluralize('category'), FactoryBot::Factory.new(:x, class: 'Admin::HTTPUser').build_class,
          FactoryBot::Factory.new(:x, class: 'Admin_Settings_1').build_class
      RUBY

      assert_equal ['"admin/http_user"', '"Admin::UserRole"', '"statuses"', '"categories"', 'Admin::HTTPUser',
                    'Admin_Settings_1'], ruby(script).lines(chomp: true)
    end

    def test_definition_files_load_in_path_order
      Dir.mktmpdir do |dir|
        dir = File.realpath(dir)
        Dir.mkdir(File.join(dir, 'factories'))
        { 'factories.rb' => 'one', 'factories/b.rb' => 'three', 'factories/a.rb' => 'two' }.each do |file, name|
          File.write(File.join(dir, file), "FactoryBot.define { factory(:#{name}) }")
        end
        script = "require 'factory_bot'; FactoryBot.find_definitions; FactoryBot.reload; " \
                 'p FactoryBot.factories.map(&:name)'

        assert_equal '[:one, :two, :three]', ruby(script, chdir: dir)
      end
    end

    # Stands in for ActiveSupport, which this suite must not depend on.
    def test_notifications_only_when_someone_listens
      script = <<~RUBY
        module ActiveSupport
          module Notifications
            LOG = []
            class << self
              attr_accessor :listening
              def notifier = self
              def listening?(_name) = listening
              def instrument(name, payload) = (LOG << [name, payload[:name]]; yield if block_given?)
            end
          end
        end
        require 'fast_rspec/batteries/factory_bot'
        FactoryBot.define { factory(:thing, class: Object) }
        FactoryBot.build(:thing)
        ActiveSupport::Notifications.listening = true
        FactoryBot.build(:thing)
        p ActiveSupport::Notifications::LOG
      RUBY

      assert_equal '[["factory_bot.before_run_factory", :thing], ["factory_bot.run_factory", :thing]]', ruby(script)
    end

    def test_an_unknown_trait_is_a_failure_of_the_run_each_time
      define { factory(:thing, class: Object) }
      runs = []
      messages = FactoryBot::Instrumentation.stub(:run_listeners?, true) do
        FactoryBot::Instrumentation.stub(:run, ->(payload, &run) { runs << payload[:traits] and run.call }) do
          Array.new(2) { raised(KeyError) { FactoryBot.build(:thing, :nope) }.message }
        end
      end

      unknown = 'Trait not registered: "nope". No registered traits. Referenced within "thing" definition'

      assert_equal [[[:nope]] * 2, [unknown] * 2], [runs, messages]
    end

    # factory_bot-blueprint has a module by that name.
    def test_the_names_that_extensions_take_are_free
      assert_equal 'nil', ruby("require 'factory_bot'; p defined?(FactoryBot::Blueprint)")
    end
  end
end
