# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      module RedirectTo
        # Rails' `assert_redirected_to`, run on the example (`scope`).
        class RedirectTo < BaseMatcher
          def initialize(scope, expected)
            super(expected)
            @scope = scope
          end

          def matches?(_response)
            match_unless_raises(ActiveSupport::TestCase::Assertion) { @scope.assert_redirected_to(expected) }
          end

          def failure_message = rescued_exception.message

          def failure_message_when_negated = "expected not to redirect to #{expected.inspect}, but did"
        end

        def redirect_to(target) = RedirectTo.new(self, target)
      end
    end
  end
end
