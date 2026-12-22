# frozen_string_literal: true

module FactoryBotRails
  # Makes `rails generate model` write a factory instead of a fixture, unless the app set
  # `config.generators.factory_bot = false`.
  class Generator
    DEFAULT_RSPEC_DIR = 'spec/factories'
    private_constant :DEFAULT_RSPEC_DIR

    def initialize(config)
      @generators = config.app_generators
    end

    def run
      return if rails_options[:factory_bot] == false

      test_framework = rails_options[:test_framework]
      if test_framework == :rspec
        directory = @generators.options.fetch(:factory_bot, {}).fetch(:dir, DEFAULT_RSPEC_DIR)
        @generators.fixture_replacement(rails_options[:fixture_replacement] || :factory_bot, dir: directory)
      else
        @generators.test_framework(test_framework, fixture: false, fixture_replacement: :factory_bot)
      end
    end

    private

    def rails_options = @generators.options[:rails]
  end
end
