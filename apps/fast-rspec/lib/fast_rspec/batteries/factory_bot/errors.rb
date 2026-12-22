# frozen_string_literal: true

module FactoryBot
  # An association refers to itself, or was given a block.
  class AssociationDefinitionError < RuntimeError; end

  # A trait refers to itself.
  class TraitDefinitionError < RuntimeError; end

  # Kept for code that rescues it; any callback name is valid today.
  class InvalidCallbackNameError < RuntimeError; end

  # A factory, sequence or trait name was registered twice.
  class DuplicateDefinitionError < RuntimeError; end

  # A sequence was registered from inside an attribute block.
  class SequenceAbuseError < RuntimeError; end

  # An attribute was declared twice in one factory.
  class AttributeDefinitionError < RuntimeError; end

  # `def` was used inside a factory or trait block.
  class MethodDefinitionError < RuntimeError; end

  # FactoryBot.lint found factories that cannot be run.
  class InvalidFactoryError < RuntimeError; end
end
