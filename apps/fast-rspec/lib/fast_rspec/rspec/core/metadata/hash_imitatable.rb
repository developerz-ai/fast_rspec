# frozen_string_literal: true

module RSpec
  module Core
    # RSpec 2 exposed plain hashes where RSpec 3 has objects. Including this keeps the object
    # usable as a Hash; attributes are those declared with the class's `attr_accessor`.
    module HashImitatable
      # Records declared attributes.
      module ClassMethods
        def hash_attribute_names
          @hash_attribute_names ||= []
        end

        def attr_accessor(*names)
          hash_attribute_names.concat(names)
          super
        end
      end

      def self.included(klass)
        klass.extend(ClassMethods)
      end

      def to_h
        extra_hash_attributes.merge(self.class.hash_attribute_names.to_h { |name| [name, __send__(name)] })
      end

      def [](key)
        issue_deprecation(:[], key)
        directly_supports_attribute?(key) ? get_value(key) : extra_hash_attributes[key]
      end

      def []=(key, value)
        issue_deprecation(:[]=, key, value)
        store_attribute(key, value)
      end

      (Hash.public_instance_methods - Object.public_instance_methods - %i[[] []= to_h]).each do |name|
        define_method(name) do |*args, &block|
          issue_deprecation(name, *args)
          hash = assigned_attributes
          result = hash.__send__(name, *args, &block)
          hash.each { |key, value| store_attribute(key, value) }
          result
        end
      end

      private

      def extra_hash_attributes
        @extra_hash_attributes ||= {}
      end

      # Overridden where Hash-style access should warn.
      def issue_deprecation(_method_name, *_args); end

      def directly_supports_attribute?(name)
        self.class.hash_attribute_names.include?(name)
      end

      def get_value(name) = __send__(name)

      def set_value(name, value) = __send__(:"#{name}=", value)

      def hash_for_delegation = to_h

      def store_attribute(key, value)
        directly_supports_attribute?(key) ? set_value(key, value) : extra_hash_attributes[key] = value
      end

      # A real Hash would not have keys for attributes nobody has set.
      def assigned_attributes
        unset = self.class.hash_attribute_names.reject { |name| instance_variable_defined?(:"@#{name}") }
        hash_for_delegation.except(*unset)
      end
    end
  end
end
