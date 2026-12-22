# frozen_string_literal: true

module RSpec
  module Support
    # Looks a qualified constant name up one module at a time, ignoring inherited constants.
    module RecursiveConstMethods
      def const_defined_on?(mod, const_name) = mod.const_defined?(const_name, false)
      def get_const_defined_on(mod, const_name) = mod.const_get(const_name, false)
      def constants_defined_on(mod) = mod.constants(false)

      def recursive_const_get(const_name)
        normalize_const_name(const_name).split('::').reduce(Object) do |mod, name|
          get_const_defined_on(mod, name)
        end
      end

      # Returns [constant, full name], or false. Yields the name so far and the next part when
      # the path runs through something that is not a module.
      def recursive_const_defined?(const_name)
        normalize_const_name(const_name).split('::').reduce([Object, '']) do |(mod, full_name), name|
          yield full_name, name if block_given? && !(Module === mod)
          return false unless const_defined_on?(mod, name)

          [get_const_defined_on(mod, name), "#{mod.name}::#{name}"]
        end
      end

      def normalize_const_name(const_name) = const_name.delete_prefix('::')
    end
  end
end
