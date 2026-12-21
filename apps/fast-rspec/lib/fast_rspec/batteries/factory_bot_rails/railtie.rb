# frozen_string_literal: true

require 'rails'
require_relative 'factory_validator'
require_relative 'file_fixture_support'
require_relative 'generator'
require_relative 'reloader'

module FactoryBotRails
  # Loads the app's factories after boot and keeps them in step with the reloader.
  class Railtie < ::Rails::Railtie
    config.factory_bot = ::ActiveSupport::OrderedOptions.new
    config.factory_bot.definition_file_paths = ::FactoryBot.definition_file_paths
    config.factory_bot.validator = FactoryValidator.new
    config.factory_bot.file_fixture_support = true

    # Rails finds generators by searching the load path. Loading them here instead would be too
    # early: their option defaults come from settings Rails applies after this block.
    generators { $LOAD_PATH << File.expand_path('load_path', __dir__) }

    initializer 'factory_bot.set_fixture_replacement' do
      Generator.new(config).run
    end

    # Rails commands may run from any directory, so relative paths belong to the app root.
    initializer 'factory_bot.set_factory_paths' do
      ::FactoryBot.definition_file_paths =
        config.factory_bot.definition_file_paths.map { |path| ::Rails.root.join(path) }
    end

    config.after_initialize do |app|
      FileFixtureSupport.install if config.factory_bot.file_fixture_support
      ::FactoryBot.find_definitions
      Reloader.new(app).run
      app.config.factory_bot.validator.run
    end
  end
end
