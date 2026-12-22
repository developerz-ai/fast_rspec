# frozen_string_literal: true

module FactoryBot
  # Which attributes end up on the instance for one combination of overridden names. Blueprint
  # keeps these, so a build only walks a ready-made list.
  class Assignment
    # Names in assignment order; `initialize_with` sees them as `attributes`.
    attr_reader :names
    attr_reader :hash_names, :setters, :evaluator_class, :null_object

    def initialize(blueprint, override_names)
      @attributes = blueprint.attribute_list
      @override_names = override_names
      @declared_names = @attributes.names
      @association_names = @attributes.associations.names
      @names = names_to_assign
      @hash_names = @names - @association_names
      @setters = @names.uniq.to_h { |name| [name, :"#{name}="] }
      @evaluator_class = evaluator_for(blueprint.evaluator_class)
      @null_object = NullObject.new(@declared_names + override_names, blueprint.build_class)
      freeze
    end

    private

    def names_to_assign
      assigned = @attributes.non_transient
      assigned.names + @override_names - @attributes.transient.names - replaced_by_alias(assigned)
    end

    # Overriding `user_id` also replaces the `user` association, and the other way round.
    def replaced_by_alias(attributes)
      @override_names.flat_map do |override|
        aliases = FactoryBot.aliases_for(override)
        attributes.select { |attribute| aliases.include?(attribute.name) && replaces?(override, attribute) }.map(&:name)
      end
    end

    # An override that is an attribute in its own right only replaces the other name when one
    # of the two is an association.
    def replaces?(override, attribute)
      return true unless @declared_names.include?(override)

      attribute.name != override && (attribute.association? || @association_names.include?(override))
    end

    def evaluator_for(base)
      undeclared = @override_names - @declared_names
      return base if undeclared.empty?

      Class.new(base) { undeclared.each { |name| define_override(name) } }
    end
  end
end
