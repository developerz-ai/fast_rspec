# frozen_string_literal: true

module FactoryBot
  # Compiles a list of attributes into an evaluator class.
  class EvaluatorClassDefiner
    attr_reader :evaluator_class

    def initialize(attributes, parent_class)
      @evaluator_class = Class.new(parent_class)
      @evaluator_class.attribute_lists = [*parent_class.attribute_lists, attributes]
      attributes.each { |attribute| @evaluator_class.define_attribute(attribute.name, body_of(attribute)) }
    end

    private

    def body_of(attribute) = attribute.is_a?(Attribute::Dynamic) ? attribute.block : attribute.to_proc
  end
end
