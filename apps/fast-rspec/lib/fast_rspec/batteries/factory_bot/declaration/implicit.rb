# frozen_string_literal: true

module FactoryBot
  class Declaration
    # A bare word: an association, a global sequence or a trait, whichever is registered.
    class Implicit < Declaration
      def initialize(name, factory = nil, ignored = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream signature
        super(name, ignored)
        @factory = factory
      end

      def to_attributes
        if FactoryBot.factories.registered?(name) then [Attribute::Association.new(name, name, {})]
        elsif Internal.sequences.registered?(name) then [Attribute::Sequence.new(name, name, ignored)]
        else
          inherit_trait
          []
        end
      end

      protected

      def state = [name, @factory, ignored]

      private

      def inherit_trait
        raise TraitDefinitionError, "Self-referencing trait '#{name}'" if @factory.name.to_s == name.to_s

        @factory.inherit_traits([name])
      end
    end
  end
end
