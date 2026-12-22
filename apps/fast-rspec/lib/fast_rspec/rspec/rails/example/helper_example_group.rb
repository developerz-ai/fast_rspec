# frozen_string_literal: true

require_relative '../view_assigns'

module RSpec
  module Rails
    # `type: :helper`: `helper` is a view with the described module and ApplicationHelper.
    module HelperExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include ::ActionView::TestCase::Behavior
      include ViewAssigns

      module ClassMethods
        # Rails guesses the module from the test's name; here it is the one described.
        def determine_constant_from_test_name(_name)
          described_class if yield(described_class)
        end
      end

      included do
        before { |example| controller.controller_path = _controller_path(example) }
      end

      def helper
        view = _view
        view.extend(::ApplicationHelper) if defined?(::ApplicationHelper)
        view.assign(view_assigns)
        view
      end

      private

      def _controller_path(example)
        example.example_group.described_class.to_s.sub('Helper', '').underscore
      end
    end
  end
end
