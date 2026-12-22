# frozen_string_literal: true

module FactoryBot
  # One trait per value of an enum attribute.
  class Enum
    def initialize(attribute_name, values = nil)
      @attribute_name = attribute_name
      @values = values
    end

    def build_traits(klass)
      attribute_name = @attribute_name
      values = @values || klass.send(Naming.pluralize(attribute_name.to_s))
      values.map do |trait_name, value|
        Trait.new(trait_name) { add_attribute(attribute_name) { value || trait_name } }
      end
    end
  end
end
