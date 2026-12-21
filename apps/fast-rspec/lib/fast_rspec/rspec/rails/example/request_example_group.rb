# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :request`: Rails' integration test session.
    module RequestExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include ::ActionDispatch::Integration::Runner
      include ::ActionDispatch::Assertions
      include Matchers::RedirectTo
      include Matchers::RenderTemplate
      include ::ActionController::TemplateAssertions
      include ::ActionDispatch::IntegrationTest::Behavior

      included { before { @routes = ::Rails.application.routes } }

      # Overridable, to point the session at another Rack app.
      def app = ::Rails.application
    end
  end
end
