# frozen_string_literal: true

require 'delegate'

module RSpec
  module Rails
    # Assertions count themselves through this accessor.
    module MinitestCounters
      attr_writer :assertions

      def assertions
        @assertions ||= 0
      end
    end

    # Offers the methods of assertion modules without mixing the modules, and the helpers they
    # bring along, into the example. Methods an assertion needs from its host still reach it.
    class AssertionDelegator < Module
      def initialize(*assertion_modules)
        host = Class.new(SimpleDelegator) { include Assertions, MinitestCounters, *assertion_modules }

        super() do
          define_method(:build_assertion_instance) { host.new(self) }

          define_method(:assertion_instance) { @assertion_instance ||= build_assertion_instance }

          assertion_modules.flat_map(&:public_instance_methods).each do |name|
            next if name == :method_missing

            define_method(name) do |*args, **options, &block|
              assertion_instance.__send__(name, *args, **options, &block)
            end
          end
        end
      end
    end
  end
end
