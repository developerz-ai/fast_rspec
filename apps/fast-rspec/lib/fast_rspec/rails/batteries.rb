# frozen_string_literal: true

module FastRspec
  # factory_bot_rails has a say in how the app boots and in what `rails generate model` writes, so
  # it cannot wait until something mentions FactoryBot. Only for an app that has factories, or
  # the gem.
  module RailsBatteries
    FACTORIES = %w[factories test/factories spec/factories].flat_map { |path| [path, "#{path}.rb"] }.freeze

    module_function

    def install!
      return if FastRspec.configuration.disabled?(:factory_bot)
      return unless Detect.gem?('factory_bot_rails') || FACTORIES.any? { |path| File.exist?(path) }

      require 'factory_bot_rails'
    end
  end
end
