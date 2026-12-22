# frozen_string_literal: true

module FactoryBot
  class Decorator
    # A registry whose names can be taken once. Methods are spelled out, not forwarded through
    # method_missing: `find` runs on every build.
    class DisallowsDuplicatesRegistry
      include Enumerable

      def initialize(registry)
        @registry = registry
      end

      def register(name, item)
        raise DuplicateDefinitionError, "#{@registry.name} already registered: #{name}" if registered?(name)

        @registry.register(name, item)
      end

      def registered?(name) = @registry.registered?(name)
      def find(name) = @registry.find(name)
      def [](name) = @registry.find(name)
      def each(&) = @registry.each(&)
      def name = @registry.name
      def clear = @registry.clear
    end
  end
end
