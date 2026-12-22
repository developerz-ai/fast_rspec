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
        helpers = const_set(:Helpers, without_teardown(::ActiveSupport::Testing::TimeHelpers))
        travel_back = helpers.instance_method(:travel_back)
        ::RSpec.configure do |config|
          config.include helpers
          config.after { travel_back.bind_call(self) }
        end
      end

      # ActiveSupport's helpers but its `after_teardown`, which calls `travel_back` by name: a
      # group that never asked for the helpers may have a `travel_back` of its own.
      def without_teardown(helpers)
        Module.new do
          (helpers.public_instance_methods(false) - [:after_teardown]).each do |name|
            define_method(name, helpers.instance_method(name))
          end
          hidden = helpers.private_instance_methods(false)
          hidden.each { |name| define_method(name, helpers.instance_method(name)) }
          private(*hidden)
        end
      end
    end
  end
end
