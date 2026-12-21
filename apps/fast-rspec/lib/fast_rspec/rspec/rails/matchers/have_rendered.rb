# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      module RenderTemplate
        # Rails' `assert_template` (rails-controller-testing), run on the example (`scope`).
        class RenderTemplateMatcher < BaseMatcher
          def initialize(scope, expected, message = nil)
            super(expected.is_a?(Symbol) ? expected.to_s : expected)
            @scope = scope
            @message = message
          end

          def matches?(_response)
            match_unless_raises(ActiveSupport::TestCase::Assertion) { @scope.assert_template(expected, @message) }
              .tap { |rendered| @redirect = redirect unless rendered }
          end

          # A redirect is the usual reason nothing was rendered.
          def failure_message
            message = rescued_exception.message
            @redirect ? "#{message[/\A(.*?)(?: but|$)/, 1]} but was a redirect to <#{@redirect}>" : message
          end

          def failure_message_when_negated = "expected not to render #{expected.inspect}, but did"

          private

          def redirect
            response = @scope.response
            return unless response.respond_to?(:redirect?) && response.redirect?

            @scope.__send__(:normalize_argument_to_redirection, response.location)
          end
        end

        def have_rendered(options, message = nil) = RenderTemplateMatcher.new(self, options, message)
        alias render_template have_rendered
      end
    end
  end
end
