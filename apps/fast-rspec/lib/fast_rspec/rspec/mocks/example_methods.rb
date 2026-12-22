# frozen_string_literal: true

module RSpec
  module Mocks
    # The API available in examples. `allow`, `receive` and the rest of the expect syntax are
    # added and removed by Syntax.
    module ExampleMethods
      include ArgumentMatchers

      # Gets `expect` when rspec-expectations has not already provided one.
      module ExpectHost; end

      def self.included(klass)
        super
        klass.class_exec { include ExpectHost unless method_defined?(:expect) }
      end

      def self.extended(object)
        super
        object.extend(ExpectHost) unless object.respond_to?(:expect)
      end

      def double(*) = ExampleMethods.declare_double(Double, *)

      def instance_double(doubled_class, *)
        ExampleMethods.declare_verifying_double(InstanceVerifyingDouble, ObjectReference.for(doubled_class), *)
      end

      def class_double(doubled_class, *)
        ExampleMethods.declare_verifying_double(ClassVerifyingDouble, ObjectReference.for(doubled_class), *)
      end

      def object_double(object_or_name, *)
        reference = ObjectReference.for(object_or_name, :allow_direct_object_refs)
        ExampleMethods.declare_verifying_double(ObjectVerifyingDouble, reference, *)
      end

      def spy(*) = double(*).as_null_object
      def instance_spy(*) = instance_double(*).as_null_object
      def object_spy(*) = object_double(*).as_null_object
      def class_spy(*) = class_double(*).as_null_object

      def allow_message_expectations_on_nil
        Mocks.space.proxy_for(nil).warn_about_expectations = false
      end

      def stub_const(constant_name, value, options = {})
        ConstantMutator.stub(constant_name, value, options)
      end

      def hide_const(constant_name)
        ConstantMutator.hide(constant_name)
      end

      def have_received(method_name, &) = Matchers::HaveReceived.new(method_name, &)

      def without_partial_double_verification
        configuration = Mocks.configuration
        previous = configuration.temporarily_suppress_partial_double_verification
        configuration.temporarily_suppress_partial_double_verification = true
        yield
      ensure
        configuration.temporarily_suppress_partial_double_verification = previous
      end

      def self.declare_verifying_double(type, reference, *)
        if Mocks.configuration.verify_doubled_constant_names? && !reference.defined?
          Mocks.error_generator.raise_verifying_double_not_defined_error(reference)
        end

        Mocks.configuration.verifying_double_callbacks.each { |callback| callback.call(reference) }
        declare_double(type, reference, *)
      end

      def self.declare_double(type, *args)
        args << {} unless Hash === args.last
        type.new(*args)
      end
    end
  end
end
