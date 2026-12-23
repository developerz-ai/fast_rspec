# frozen_string_literal: true

module FactoryBot
  # A pending call of a factory. Strategies receive one per association and decide how to run it.
  class FactoryRunner
    def initialize(name, strategy, traits_and_overrides)
      @name = name
      @strategy = strategy
      @overrides = Arguments.extract_options!(traits_and_overrides)
      @traits = traits_and_overrides
    end

    def run(strategy = @strategy, &)
      factory = Internal.factory_by_name(@name)
      factory.compile
      # `create(:user, (:admin if boss))` has nil for a trait, which means none.
      factory = factory.with_traits(@traits) if @traits.any?
      return factory.run(strategy, @overrides, &) unless Instrumentation.run_listeners?

      payload = { name: @name, strategy: strategy, traits: @traits, overrides: @overrides, factory: factory }
      Instrumentation.run(payload) { factory.run(strategy, @overrides, &) }
    end
  end
end
