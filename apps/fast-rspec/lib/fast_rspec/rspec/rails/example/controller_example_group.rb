# frozen_string_literal: true

require_relative '../route_set_support'

module RSpec
  module Rails
    ControllerAssertionDelegator = AssertionDelegator.new(::ActionDispatch::Assertions::RoutingAssertions)

    # `type: :controller`: Rails' functional test case with the controller as subject.
    module ControllerExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include ::ActionController::TestCase::Behavior
      include ViewRendering
      include Matchers::RedirectTo
      include Matchers::RenderTemplate
      include Matchers::RoutingMatchers
      include ControllerAssertionDelegator
      include RouteSetSupport

      # Names the throwaway class `controller { … }` makes. Rails derives paths and layouts from
      # a controller's name: it takes its parent's, unless that is no real controller.
      module AnonymousName
        def self.root = defined?(::ApplicationController) ? ::ApplicationController : ::ActionController::Base

        def name
          superclass == AnonymousName.root || superclass.abstract? ? 'AnonymousController' : superclass.name
        end
      end

      module BypassRescue
        def rescue_with_handler(exception) = raise(exception)
      end

      module ClassMethods
        def controller_class = described_class

        # Tests an ad hoc subclass of the described (or given) controller, routed as a resource.
        def controller(base_class = nil, &)
          base_class ||= controller_class if RSpec.configuration.infer_base_class_for_anonymous_controllers?
          anonymous = Class.new(base_class || AnonymousName.root) { extend AnonymousName }
          anonymous.class_exec(&)
          define_singleton_method(:controller_class) { anonymous }

          before { route_anonymous_controller }
          after { restore_routes }
        end
      end

      included do
        subject { controller }

        around do |example|
          enabled = ::ActionController::Base.allow_forgery_protection
          ::ActionController::Base.allow_forgery_protection = false
          example.run
        ensure
          ::ActionController::Base.allow_forgery_protection = enabled
        end
      end

      attr_reader :controller

      # Lets errors the controller would handle with `rescue_from` reach the example.
      def bypass_rescue = controller.extend(BypassRescue)

      private

      def route_anonymous_controller
        @orig_routes = routes
        name = @controller.respond_to?(:controller_name) ? @controller.controller_name.to_sym : :anonymous
        path = @controller.respond_to?(:controller_path) ? @controller.controller_path : name.to_s
        scope = path.rpartition('/').first.presence

        self.routes = ::ActionDispatch::Routing::RouteSet.new.tap do |set|
          set.draw { resources(name, as: "anonymous_#{path.tr('/', '_')}", module: scope, path: path) }
        end
      end

      def restore_routes
        self.routes = @orig_routes
        @orig_routes = nil
      end

      def respond_to_missing?(name, include_private = false) = named_route?(name) || super

      # Named route helpers belong to the controller, which knows the current request.
      def method_missing(name, ...)
        named_route?(name) ? controller.public_send(name, ...) : super
      end

      def named_route?(name)
        [@routes, @orig_routes].any? { |set| set&.named_routes&.route_defined?(name) }
      end
    end
  end
end
