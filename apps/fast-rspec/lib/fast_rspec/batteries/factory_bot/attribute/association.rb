# frozen_string_literal: true

module FactoryBot
  class Attribute
    # Built by running another factory.
    class Association < Attribute
      attr_reader :factory

      def initialize(name, factory, overrides)
        super(name, false)
        @factory = factory
        @overrides = overrides
      end

      def association? = true

      def to_proc
        # `factory:` may itself be a list: [:user, :admin, { name: "x" }].
        factory_name, *traits_and_overrides = [@factory, @overrides].flatten
        -> { association(factory_name, *traits_and_overrides) }
      end
    end
  end
end
