# frozen_string_literal: true

module FastRspec
  module Wiring
    # `sign_in user` wherever there is something to sign in to. The helpers reset Warden after
    # each test themselves.
    module Devise
      INTEGRATION_TYPES = %i[request system feature].freeze
      CONTROLLER_TYPES = %i[controller view helper].freeze

      module_function

      def applies? = defined?(::Devise::Test) ? true : false

      # Including a module once more changes nothing.
      def configured_by_user? = false

      def install!(frontend)
        frontend == :rspec ? include_in_examples : include_in_test_cases
      end

      def include_in_examples
        ::RSpec.configure do |config|
          INTEGRATION_TYPES.each { |type| config.include ::Devise::Test::IntegrationHelpers, type: type }
          CONTROLLER_TYPES.each { |type| config.include ::Devise::Test::ControllerHelpers, type: type }
        end
      end
      private_class_method :include_in_examples

      # When (and if) Rails loads each of them.
      def include_in_test_cases
        %i[action_dispatch_integration_test action_dispatch_system_test_case].each do |test_case|
          ::ActiveSupport.on_load(test_case) { include ::Devise::Test::IntegrationHelpers }
        end
        ::ActiveSupport.on_load(:action_controller_test_case) { include ::Devise::Test::ControllerHelpers }
      end
      private_class_method :include_in_test_cases
    end
  end
end
