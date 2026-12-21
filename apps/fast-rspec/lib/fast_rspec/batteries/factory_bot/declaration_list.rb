# frozen_string_literal: true

module FactoryBot
  # Declarations of one factory or trait, in source order.
  class DeclarationList
    include Enumerable

    def initialize(name = nil)
      @name = name
      @declarations = []
      @overridable = false
    end

    def each(&) = @declarations.each(&)

    # From now on a declaration replaces earlier ones of the same name (FactoryBot.modify).
    def overridable = @overridable = true

    def declare_attribute(declaration)
      @declarations.delete_if { |existing| existing.name == declaration.name } if @overridable
      @declarations << declaration
      declaration
    end

    def recompile = @attributes = nil

    def attributes
      @attributes ||= AttributeList.new(@name).tap do |list|
        @declarations.flat_map(&:to_attributes).each { |attribute| list.define_attribute(attribute) }
      end
    end
  end
end
