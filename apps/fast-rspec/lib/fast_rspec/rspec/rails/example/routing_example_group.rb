# frozen_string_literal: true

require_relative '../route_set_support'

module RSpec
  module Rails
    RoutingAssertionDelegator = AssertionDelegator.new(::ActionDispatch::Assertions::RoutingAssertions)

    # `type: :routing`
    module RoutingExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include Matchers::RoutingMatchers
      include Matchers::RoutingMatchers::RouteHelpers
      include RoutingAssertionDelegator
      include RouteSetSupport

      private

      # `posts_path` and friends, of whichever route set is in use.
      def respond_to_missing?(name, include_private = false)
        (@routes && @routes.url_helpers.respond_to?(name)) || super
      end

      def method_missing(name, ...)
        routes&.url_helpers.respond_to?(name) ? routes.url_helpers.public_send(name, ...) : super
      end
    end
  end
end
