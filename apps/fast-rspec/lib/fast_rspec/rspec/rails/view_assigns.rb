# frozen_string_literal: true

module RSpec
  module Rails
    # `assign(:post, post)`: instance variables for the view under test.
    module ViewAssigns
      def assign(key, value)
        _encapsulated_assigns[key] = value
      end

      def view_assigns = super.merge(_encapsulated_assigns)

      private

      # Not named after its purpose: Rails copies the example's other ivars into the view.
      def _encapsulated_assigns
        @_encapsulated_assigns ||= {}
      end
    end
  end
end
