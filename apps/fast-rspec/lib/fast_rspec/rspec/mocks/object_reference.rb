# frozen_string_literal: true

module RSpec
  module Mocks
    # What a verifying double stands for: a module, an object, or a constant that may not be
    # loaded.
    class ObjectReference
      # Classes may define a `name` of their own.
      MODULE_NAME_METHOD = Module.instance_method(:name)
      private_constant :MODULE_NAME_METHOD

      def self.for(object_module_or_name, allow_direct_object_refs = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
        case object_module_or_name
        when Module
          name = MODULE_NAME_METHOD.bind_call(object_module_or_name)
          name ? NamedObjectReference.new(name) : DirectObjectReference.new(object_module_or_name)
        when String then NamedObjectReference.new(object_module_or_name)
        else
          unless allow_direct_object_refs
            raise ArgumentError, "Module or String expected, got #{object_module_or_name.inspect}"
          end

          DirectObjectReference.new(object_module_or_name)
        end
      end
    end

    class DirectObjectReference
      attr_reader :target

      def initialize(object)
        @target = object
      end

      def description = target.inspect

      def const_to_replace
        raise ArgumentError, 'Can not perform constant replacement with an anonymous object.'
      end

      def defined? = true

      def when_loaded
        yield target
      end
    end

    class NamedObjectReference
      attr_reader :const_to_replace
      alias description const_to_replace

      def initialize(const_name)
        @const_to_replace = const_name
      end

      def defined? = !!target

      # The original, even while the constant is stubbed, e.g. with this very double.
      def target
        return @target if defined?(@target)

        @target = Constant.original(const_to_replace).original_value
      end

      def when_loaded
        yield target if target
      end
    end
  end
end
