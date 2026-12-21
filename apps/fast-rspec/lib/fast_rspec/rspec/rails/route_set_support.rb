# frozen_string_literal: true

module RSpec
  module Rails
    # The route set the examples of a group use: the app's, unless the group picks another with
    # `routes { MyEngine::Engine.routes }`.
    module RouteSetSupport
      extend ActiveSupport::Concern

      module ClassMethods
        def routes
          before { self.routes = yield }
        end
      end

      included { before { self.routes = ::Rails.application.routes } }

      attr_reader :routes

      # Rails' routing assertions run on the delegator and read its @routes.
      def routes=(routes)
        @routes = routes
        assertion_instance.instance_variable_set(:@routes, routes)
      end
    end
  end
end
