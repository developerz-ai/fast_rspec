# frozen_string_literal: true

module FactoryBot
  # The parent of factories that have none.
  class NullFactory
    attr_reader :definition

    def initialize
      @definition = Definition.new(:null_factory)
    end

    def compile = nil
    def class_name = nil
    def evaluator_class = Evaluator
    def defined_traits = definition.defined_traits
    def callbacks = definition.callbacks
    def attributes = definition.attributes
    def constructor = definition.constructor
    def to_create = definition.to_create
  end
end
