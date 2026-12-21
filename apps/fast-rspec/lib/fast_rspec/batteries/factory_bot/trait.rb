# frozen_string_literal: true

module FactoryBot
  # A named, reusable group of declarations.
  class Trait
    attr_reader :name, :definition

    def initialize(name, uri_paths: nil, &block)
      @name = name.to_s
      @block = block
      @definition = Definition.new(@name, uri_manager: UriManager.new(names, paths: uri_paths))
      DefinitionProxy.new(@definition).instance_eval(&block) if block
    end

    def names = [@name]

    # Compiling binds a trait to the factory using it, so a copy starts from the block again.
    def clone = Trait.new(name, uri_paths: definition.uri_manager.paths, &block)

    def ==(other) = name == other.name && block == other.block

    def klass = definition.klass

    def klass=(klass)
      definition.klass = klass
    end

    def attributes = definition.attributes
    def callbacks = definition.callbacks
    def constructor = definition.constructor
    def to_create = definition.to_create
    def define_trait(trait) = definition.define_trait(trait)

    protected

    attr_reader :block
  end
end
