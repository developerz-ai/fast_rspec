# frozen_string_literal: true

require 'fast_rspec/rspec/mocks/verifying_proxy'

module RSpec
  module Mocks
    # A double that keeps to the interface of a real class or object.
    module VerifyingDouble
      def initialize(doubled_module, *args)
        @doubled_module = doubled_module
        name = args.shift if String === args.first || Symbol === args.first
        @__sending_message = nil
        super(name, *args)
      end

      def respond_to?(message, include_private = false) # rubocop:disable Style/OptionalBooleanParameter -- Ruby's signature
        return super unless null_object?

        reference = __mock_proxy.method_reference(message)
        case reference.visibility
        when :public then true
        when :private, :protected then include_private
        else !reference.unimplemented?
        end
      end

      # A null object only takes messages the real thing would, though `send` may reach private
      # methods there too.
      def method_missing(message, *args, &) # rubocop:disable Style/MissingRespondToMissing -- see `respond_to?`
        if null_object?
          if @__sending_message == message
            __mock_proxy.ensure_implemented(message)
          else
            __mock_proxy.ensure_publicly_implemented(message)
          end
          __mock_proxy.validate_arguments!(message, args)
        end

        super
      end

      # Ruby warns about redefining this one; it is done on purpose, to notice private calls.
      verbose = $VERBOSE
      $VERBOSE = nil
      ruby2_keywords def __send__(name, *args, &) # rubocop:disable Naming/MethodName
        @__sending_message = name
        super
      ensure
        @__sending_message = nil
      end
      $VERBOSE = verbose

      ruby2_keywords def send(name, *, &)
        __send__(name, *, &)
      end
    end

    class InstanceVerifyingDouble
      include TestDouble
      include VerifyingDouble

      def __build_mock_proxy(order_group)
        VerifyingProxy.new(self, order_group, @doubled_module, InstanceMethodReference)
      end
    end

    module ObjectVerifyingDoubleMethods
      include TestDouble
      include VerifyingDouble

      def as_stubbed_const(options = {})
        ConstantMutator.stub(@doubled_module.const_to_replace, self, options)
        self
      end

      private

      def __build_mock_proxy(order_group)
        VerifyingProxy.new(self, order_group, @doubled_module, ObjectMethodReference)
      end
    end

    class ObjectVerifyingDouble
      include ObjectVerifyingDoubleMethods
    end

    # A Module, so that it can stand in for a class where one is required.
    class ClassVerifyingDouble < Module
      include ObjectVerifyingDoubleMethods
    end
  end
end
