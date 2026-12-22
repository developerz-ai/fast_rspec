# frozen_string_literal: true

require_relative '../system_screenshots'

module RSpec
  module Rails
    # `type: :system`: Rails' system tests, a Capybara session against the app in a real server.
    module SystemExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include Matchers::RedirectTo
      include Matchers::RenderTemplate
      include ::ActionDispatch::Integration::Runner
      include ::ActionDispatch::Assertions
      include ::ActionController::TemplateAssertions

      DEFAULT_DRIVER = :selenium_chrome_headless
      CHARS_TO_TRANSLATE = SystemScreenshots::CHARS_TO_TRANSLATE

      # Loads Rails' part, which needs Capybara, the first time a group is a system spec.
      def self.load_system_testing
        require 'capybara'
        require 'action_dispatch/system_test_case'
        ::ActionDispatch::SystemTesting::Server.silence_puma = true
      rescue LoadError => e
        abort "LoadError: #{e.message}. System specs need capybara and a web server: add capybara to your " \
              'Gemfile and configure a server (e.g. `Capybara.server = :puma`).'
      end

      # Uses the default driver in examples whose own hooks picked none. Being added when the
      # group is about to run, the hook comes after all of the group's.
      module DefaultDriver
        def new(...)
          use_default_driver unless @_default_driver_hook
          super
        end

        private

        def use_default_driver
          @_default_driver_hook = true
          group = self
          before do
            next unless @driver.nil? && instance_of?(group)

            name, options = CapybaraSupport.system_driver || [DEFAULT_DRIVER, {}]
            driven_by(name, **options)
          end
        end
      end

      included do
        SystemExampleGroup.load_system_testing
        extend DefaultDriver
        include ::ActionDispatch::SystemTesting::TestHelpers::SetupAndTeardown
        include ::ActionDispatch::SystemTesting::TestHelpers::ScreenshotHelper
        include SystemScreenshots

        attr_reader :driver

        before { @routes = ::Rails.application.routes }
      end

      def app = ::Rails.application

      def driven_by(driver, **, &)
        @driver = ::ActionDispatch::SystemTestCase.driven_by(driver, **, &).tap(&:use)
      end

      def served_by(**) = ::ActionDispatch::SystemTestCase.served_by(**)
    end
  end
end
