# frozen_string_literal: true

module FactoryBot
  class Decorator
    # `self` inside an `initialize_with` block. Remembers which attributes the block read, so
    # they are not assigned a second time.
    class ConstructorScope < AttributeHash
      attr_reader :__invoked_methods__

      def initialize(evaluator, build_class, attribute_names)
        super(evaluator, attribute_names)
        @build_class = build_class
        @__invoked_methods__ = []
      end

      def new(...) = @build_class.new(...)

      def method_missing(name, ...) # rubocop:disable Style/MissingRespondToMissing -- see Decorator
        @__invoked_methods__ << name
        super
      end

      private

      def __read__(name)
        @__invoked_methods__ << name
        super
      end
    end
  end
end
