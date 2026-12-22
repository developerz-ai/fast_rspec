# frozen_string_literal: true

module RSpec
  module Rails
    # The request path a set of route parameters leads to.
    class ViewPathBuilder
      def initialize(route_set)
        @url_helpers = route_set.url_helpers
      end

      # A view need not be routable, so the reason it is not becomes the path.
      def path_for(path_params)
        @url_helpers.url_for(path_params.merge(only_path: true))
      rescue StandardError => e
        e.message
      end
    end
  end
end
