# frozen_string_literal: true

require_relative 'batteries'

module FastRspec
  # What fast_rspec adds to a Rails app outside of a test run (generators, rake tasks, mail
  # previews) and the hook that sets up Rails' own test cases once a run loads them. The app may
  # load this in development too, so it does next to nothing by itself.
  class Railtie < ::Rails::Railtie
    RailsBatteries.install!

    if Detect.rspec?
      config.app_generators.test_framework :rspec
      config.app_generators.integration_tool :rspec
    end

    # Rails hides them from `rails generate` once they are what it calls itself.
    generators { ::Rails::Generators.hidden_namespaces.reject! { |name| name.to_s.start_with?('rspec') } }

    rake_tasks { load 'fast_rspec/rspec/rails/tasks/rspec.rake' if Detect.rspec? }

    initializer 'fast_rspec.spec_directories', before: 'action_mailer.set_configs' do |app|
      next unless ::Rails.root.join('spec').directory?

      require 'fast_rspec/rails/spec_directories'
      SpecDirectories.new(app).register
    end

    # In a subprocess of a test, `rails db:test:prepare` say.
    Isolation::Databases::Remade.resume if ENV.key?('FAST_RSPEC_CLONES')

    ::ActiveSupport.on_load(:active_support_test_case) do
      require 'fast_rspec/rails/test_case'
      RailsTestCase.prepare(self)
    end
  end
end
