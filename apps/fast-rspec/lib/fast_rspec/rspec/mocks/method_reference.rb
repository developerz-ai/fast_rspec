# frozen_string_literal: true

module RSpec
  module Mocks
    # A method of whatever an object reference points to. While that is not loaded, everything
    # is presumed to be in order.
    class MethodReference
      def self.for(object_reference, method_name) = new(object_reference, method_name)

      # nil when there is no such method.
      def self.instance_method_visibility_for(klass, method_name)
        if klass.public_method_defined?(method_name) then :public
        elsif klass.private_method_defined?(method_name) then :private
        elsif klass.protected_method_defined?(method_name) then :protected
        end
      end

      class << self
        alias method_defined_at_any_visibility? instance_method_visibility_for
      end

      def self.method_visibility_for(object, method_name)
        visibility = instance_method_visibility_for(class << object; self; end, method_name)
        return visibility if visibility

        # `respond_to?` may itself be mocked.
        respond_to = Mocks.space.proxy_for(object).method_double_if_exists_for_message(:respond_to?)
        :public if respond_to&.original_method&.call(method_name) || object.respond_to?(method_name)
      end

      def initialize(object_reference, method_name)
        @object_reference = object_reference
        @method_name = method_name
      end

      def implemented?
        @object_reference.when_loaded { |target| method_implemented?(target) }
      end

      def unimplemented?
        @object_reference.when_loaded { return !implemented? }
        false
      end

      def defined?
        @object_reference.when_loaded { |target| method_defined?(target) }
      end

      def visibility
        @object_reference.when_loaded { |target| return visibility_from(target) }
        :public
      end

      # Yields nothing when the method only exists through `method_missing`.
      def with_signature
        signature = @signature ||= @object_reference.when_loaded do |target|
          Support::MethodSignature.new(find_method(target)) if method_defined?(target)
        end
        yield signature if signature
      end
    end

    class InstanceMethodReference < MethodReference
      private

      def method_implemented?(mod) = MethodReference.method_defined_at_any_visibility?(mod, @method_name)
      alias method_defined? method_implemented?

      def find_method(mod) = mod.instance_method(@method_name)

      def visibility_from(mod) = MethodReference.instance_method_visibility_for(mod, @method_name)
    end

    class ObjectMethodReference < MethodReference
      def self.for(object_reference, method_name)
        if ClassNewMethodReference.applies_to?(method_name) { object_reference.when_loaded(&:itself) }
          ClassNewMethodReference.new(object_reference, method_name)
        else
          super
        end
      end

      private

      def method_implemented?(object) = object.respond_to?(@method_name, true)

      def method_defined?(object) = (class << object; self; end).method_defined?(@method_name)

      def find_method(object) = object.method(@method_name)

      def visibility_from(object) = MethodReference.method_visibility_for(object, @method_name)
    end

    # `Class#new` accepts anything; what counts is `initialize`.
    class ClassNewMethodReference < ObjectMethodReference
      CLASS_NEW = ::Class.instance_method(:new)
      private_constant :CLASS_NEW

      # The block gives the object, which only matters for `new`.
      def self.applies_to?(method_name)
        return false unless method_name == :new

        klass = yield
        ::Class === klass && klass.respond_to?(:new, true) &&
          Support.method_handle_for(klass, :new) == CLASS_NEW.bind(klass)
      end

      def with_signature
        @object_reference.when_loaded do |klass|
          yield Support::MethodSignature.new(klass.instance_method(:initialize))
        end
      end
    end
  end
end
