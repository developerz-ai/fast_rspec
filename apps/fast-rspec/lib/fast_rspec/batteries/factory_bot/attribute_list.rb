# frozen_string_literal: true

module FactoryBot
  # Ordered attributes of a factory or trait.
  class AttributeList
    include Enumerable

    def initialize(name = nil, attributes = [])
      @name = name
      @attributes = attributes
    end

    def each(&) = @attributes.each(&)

    def define_attribute(attribute)
      reject_self_reference(attribute)
      raise AttributeDefinitionError, "Attribute already defined: #{attribute.name}" if names.include?(attribute.name)

      @attributes << attribute
      attribute
    end

    # Unlike define_attribute, a repeated name is an override here.
    def apply_attributes(attributes) = @attributes.concat(attributes.to_a)

    def names = @attributes.map(&:name)
    def associations = AttributeList.new(@name, select(&:association?))
    def transient = AttributeList.new(@name, select(&:transient))
    def non_transient = AttributeList.new(@name, reject(&:transient))

    private

    def reject_self_reference(attribute)
      return unless attribute.respond_to?(:factory) && attribute.factory == @name

      raise AssociationDefinitionError, "Self-referencing association '#{attribute.name}' in '#{attribute.factory}'"
    end
  end
end
