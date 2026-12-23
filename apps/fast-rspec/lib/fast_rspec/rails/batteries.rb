# frozen_string_literal: true

module FastRspec
  # factory_bot_rails has a say in how the app boots and in what `rails generate model` writes, so
  # it cannot wait until something mentions FactoryBot. Only for a project that uses it.
  module RailsBatteries
    module_function

    def install!
      return if FastRspec.configuration.disabled?(:factory_bot)

      require 'factory_bot_rails' if Batteries::FactoryBot::Project.uses_rails_gem?
    end
  end
end
