# frozen_string_literal: true

module FactoryBot
  class Declaration
    # `association :author, :trait, factory: :user, name: "x"`
    class Association < Declaration
      def initialize(name, *options)
        super(name, false)
        @options = options.dup
        @overrides = Arguments.extract_options!(options).dup
        @factory_name = @overrides.delete(:factory) || name
        @traits = options
      end

      def to_attributes
        reject_declarations
        [Attribute::Association.new(name, @factory_name, [@traits, @overrides].flatten)]
      end

      protected

      def state = [name, @options]

      private

      # A bare word inside the block (`factory: user`) is a declaration, not a name.
      def reject_declarations
        reject(@factory_name, 'factory argument', 'factory')
        @overrides.each { |attribute, value| reject(value, 'attribute override', attribute) }
      end

      def reject(value, role, key)
        return unless value.is_a?(Declaration)

        raise ArgumentError, <<~MSG
          Association '#{name}' received an invalid #{role}.
          Did you mean? '#{key}: :#{value.name}'
        MSG
      end
    end
  end
end
