# frozen_string_literal: true

module FactoryBot
  class Decorator
    # Adds `attributes`: the listed attributes of the component as a hash.
    class AttributeHash < Decorator
      def initialize(component, attribute_names = [])
        super(component)
        @attribute_names = attribute_names
      end

      def attributes = @attribute_names.to_h { |name| [name, __read__(name)] }

      private

      def __read__(name) = @component.__send__(name)
    end
  end
end
