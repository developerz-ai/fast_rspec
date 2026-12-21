# frozen_string_literal: true

require 'fast_rspec/rspec/support/method_signature_verifier'
require 'fast_rspec/rspec/mocks/verifying_message_expectation'
require 'fast_rspec/rspec/mocks/method_reference'
require 'fast_rspec/rspec/mocks/object_reference'

module RSpec
  module Mocks
    # Only allows to mock what exists. The including class provides `method_reference(name)`.
    module VerifyingProxyMethods
      def add_stub(method_name, ...)
        ensure_implemented(method_name)
        super
      end

      def add_simple_stub(method_name, *)
        ensure_implemented(method_name)
        super
      end

      def add_message_expectation(method_name, ...)
        ensure_implemented(method_name)
        super
      end

      def ensure_implemented(method_name)
        return unless method_reference(method_name).unimplemented?

        @error_generator.raise_unimplemented_error(@doubled_module, method_name, object)
      end

      def ensure_publicly_implemented(method_name)
        ensure_implemented(method_name)
        visibility = method_reference(method_name).visibility
        @error_generator.raise_non_public_error(method_name, visibility) unless visibility == :public
      end
    end

    # For instance_double and its kin.
    class VerifyingProxy < TestDoubleProxy
      include VerifyingProxyMethods

      def initialize(object, order_group, doubled_module, method_reference_class)
        super(object, order_group)
        @doubled_module = doubled_module
        @method_reference_class = method_reference_class
        @method_references = {}
      end

      def method_reference(name)
        @method_references[name] ||= @method_reference_class.for(@doubled_module, name)
      end

      def visibility_for(method_name) = method_reference(method_name).visibility

      def validate_arguments!(method_name, args)
        method_double_for(method_name).validate_arguments!(args)
      end

      private

      def build_method_double(name)
        VerifyingMethodDouble.new(object, name, self, method_reference(name))
      end
    end

    # For real objects under `verify_partial_doubles`.
    class VerifyingPartialDoubleProxy < PartialDoubleProxy
      include VerifyingProxyMethods

      def initialize(object, expectation_ordering, callbacks = nil)
        super(object, expectation_ordering)
        @doubled_module = DirectObjectReference.new(object)
        if callbacks
          callbacks.call(@doubled_module)
        else
          Mocks.configuration.verifying_double_callbacks.each { |callback| callback.call(@doubled_module) }
        end
      end

      def ensure_implemented(_method_name)
        super unless Mocks.configuration.temporarily_suppress_partial_double_verification
      end

      # The method doubles know the real methods, as they keep them.
      def method_reference(name) = method_double_for(name)

      private

      def build_method_double(name) = VerifyingExistingMethodDouble.for(object, name, self)
    end

    class VerifyingPartialClassDoubleProxy < VerifyingPartialDoubleProxy
      include PartialClassDoubleProxyMethods
    end

    # Checks the arguments of calls against the real method's signature.
    class VerifyingMethodDouble < MethodDouble
      def initialize(object, method_name, proxy, method_reference)
        super(object, method_name, proxy)
        @method_reference = method_reference
      end

      def add_expectation(...)
        super.tap { |expectation| expectation.method_reference = @method_reference }
      end

      def add_stub(...)
        super.tap { |stub| stub.method_reference = @method_reference }
      end

      ruby2_keywords def proxy_method_invoked(_object, *args, &)
        validate_arguments!(args)
        super
      end

      def validate_arguments!(actual_args)
        @method_reference.with_signature do |signature|
          verifier = Support::StrictSignatureVerifier.new(signature, actual_args)
          raise ArgumentError, verifier.error_message unless verifier.valid?
        end
      end

      private

      def message_expectation_class = VerifyingMessageExpectation
    end

    # A method of a real object, and its own reference to it.
    class VerifyingExistingMethodDouble < VerifyingMethodDouble
      def self.for(object, method_name, proxy)
        type = if ClassNewMethodReference.applies_to?(method_name) { object }
                 VerifyingExistingClassNewMethodDouble
               elsif Mocks.configuration.temporarily_suppress_partial_double_verification
                 MethodDouble
               else
                 self
               end
        type.new(object, method_name, proxy)
      end

      def initialize(object, method_name, proxy)
        super(object, method_name, proxy, self)
        @valid_method = object.respond_to?(method_name, true)
        original_method
      end

      def with_signature
        yield @signature ||= Support::MethodSignature.new(original_implementation_callable) # rubocop:disable Naming/MemoizedInstanceVariableName
      end

      def unimplemented? = !@valid_method
    end

    class VerifyingExistingClassNewMethodDouble < VerifyingExistingMethodDouble
      def with_signature
        yield Support::MethodSignature.new(object.instance_method(:initialize))
      end
    end
  end
end
