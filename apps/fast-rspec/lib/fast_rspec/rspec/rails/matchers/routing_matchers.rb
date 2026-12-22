# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # The actual value is a request, as `get('/posts')` or `{ get: '/posts' }`.
      module RoutingMatchers
        class RouteToMatcher < BaseMatcher
          # 'posts#show', id: '1' or the same as one hash.
          def initialize(scope, target, options = {})
            unless target.is_a?(Hash)
              controller, action = target.split('#')
              target = { controller: controller, action: action }
            end
            super(options.merge(target))
            @scope = scope
          end

          def matches?(request)
            @actual = request
            verb, url = request.first
            path, query = url.split('?')
            match_unless_raises(ActiveSupport::TestCase::Assertion, ::ActionController::RoutingError) do
              @scope.assert_recognizes(expected, { method: verb, path: path }, Rack::Utils.parse_nested_query(query))
            end
          end

          def description = "route #{actual.inspect} to #{expected.inspect}"

          def failure_message = rescued_exception.message

          def failure_message_when_negated = "expected #{actual.inspect} not to route to #{expected.inspect}"
        end

        class BeRoutableMatcher < BaseMatcher
          def initialize(scope)
            super()
            @scope = scope
          end

          def matches?(request)
            @actual = request
            verb, path = request.first
            match_unless_raises(::ActionController::RoutingError) do
              @destination = @scope.routes.recognize_path(path, method: verb)
            end
          end

          def description = 'be routable'

          def failure_message = "expected #{actual.inspect} to be routable"

          def failure_message_when_negated
            "expected #{actual.inspect} not to be routable, but it routes to #{@destination.inspect}"
          end
        end

        # Requests for these matchers: `expect(get('/posts')).to route_to('posts#index')`.
        module RouteHelpers
          %i[get post put patch delete options head].each do |verb|
            define_method(verb) { |path| { verb => path } }
          end
        end

        def route_to(...) = RouteToMatcher.new(self, ...)

        def be_routable = BeRoutableMatcher.new(self)
      end
    end
  end
end
