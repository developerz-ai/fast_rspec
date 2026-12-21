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
        ::RSpec.configure do |config|
          config.include ::ActiveSupport::Testing::TimeHelpers
          config.after { travel_back }
        end
      end
    end
  end
end
