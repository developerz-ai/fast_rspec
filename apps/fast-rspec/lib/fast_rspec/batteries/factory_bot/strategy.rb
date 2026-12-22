# frozen_string_literal: true

module FactoryBot
  # What a run does with the evaluated factory. A strategy answers `result(evaluation)`,
  # `association(runner)` and `to_sym`; users register their own.
  module Strategy
    def self.lookup_strategy(name_or_class)
      name_or_class.is_a?(Class) ? name_or_class : Internal.strategy_by_name(name_or_class)
    end
  end
end

require_relative 'strategy/attributes_for'
require_relative 'strategy/build'
require_relative 'strategy/create'
require_relative 'strategy/null'
require_relative 'strategy/stub'
