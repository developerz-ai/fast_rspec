# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :feature`: Capybara sessions with the app's URL helpers.
    module FeatureExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup

      # The host Capybara's rack_test driver uses.
      DEFAULT_HOST = 'www.example.com'

      included do
        app = ::Rails.application
        if app.respond_to?(:routes)
          include app.routes.url_helpers
          include app.routes.mounted_helpers

          # A group nested in a request spec has its URLs built by that spec's session.
          if respond_to?(:default_url_options)
            self.default_url_options = { host: DEFAULT_HOST }.merge(default_url_options)
          end
        end
      end

      def visit(*)
        return super if defined?(super)

        raise "Capybara not loaded, please add it to your Gemfile:\n\ngem \"capybara\""
      end
    end
  end
end
