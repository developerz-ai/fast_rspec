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
        integration = integration_helpers
        controller = controller_helpers
        ::RSpec.configure do |config|
          INTEGRATION_TYPES.each { |type| config.include integration, type: type }
          CONTROLLER_TYPES.each { |type| config.include controller, type: type }
        end
      end
      private_class_method :include_in_examples

      # When (and if) Rails loads each of them.
      def include_in_test_cases
        integration = integration_helpers
        controller = controller_helpers
        %i[action_dispatch_integration_test action_dispatch_system_test_case].each do |test_case|
          ::ActiveSupport.on_load(test_case) { include integration }
        end
        ::ActiveSupport.on_load(:action_controller_test_case) { include controller }
      end
      private_class_method :include_in_test_cases

      # With Warden's helpers, which Devise's include for `login_as` and `logout`.
      def integration_helpers
        devise = OptionalHelpers.of(::Devise::Test::IntegrationHelpers)
        warden = OptionalHelpers.of(::Warden::Test::Helpers)
        devise.define_singleton_method(:included) do |base|
          base.include(warden)
          base.setup { ::Warden.test_mode! }
          base.teardown { ::Warden.test_reset! }
        end
        devise
      end
      private_class_method :integration_helpers

      # `process` has to go on wrapping that of Rails, so it is a real copy but for the two.
      def controller_helpers
        names = %i[sign_in sign_out]
        optional = OptionalHelpers.of(::Devise::Test::ControllerHelpers, names)
        ::Devise::Test::ControllerHelpers.dup.tap { |copy| copy.__send__(:remove_method, *names).include(optional) }
      end
      private_class_method :controller_helpers
    end
  end
end
