# frozen_string_literal: true

module FastRspec
  module Wiring
    # `travel_to` and `freeze_time` in every example, undone after it. Rails' own test case has
    # them already.
    module TimeHelpers
      module_function

      def applies? = defined?(::ActiveSupport::Testing) ? true : false

      # Including the module once more changes nothing.
      def configured_by_user? = false

      def install!(frontend)
        return if frontend != :rspec || @installed

        @installed = true
        require 'active_support/testing/time_helpers'
        helpers = ::ActiveSupport::Testing::TimeHelpers
        # Its `after_teardown` calls `travel_back` by name: a group that never asked for the helpers
        # may have a `travel_back` of its own.
        names = helpers.public_instance_methods(false) - [:after_teardown]
        optional = const_set(:Helpers, OptionalHelpers.of(helpers, names))
        travel_back = helpers.instance_method(:travel_back)
        ::RSpec.configure do |config|
          config.include optional
          config.after { travel_back.bind_call(self) }
        end
      end
    end
  end
end
