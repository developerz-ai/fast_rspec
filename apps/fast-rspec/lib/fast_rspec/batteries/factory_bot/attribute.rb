# frozen_string_literal: true

module FactoryBot
  # A named value of a factory, computed by a block that runs on the evaluator.
  class Attribute
    attr_reader :name, :ignored

    def initialize(name, ignored)
      @name = name.to_sym
      @ignored = ignored
    end

    def to_proc = -> {}
    def association? = false
    def alias_for?(attribute) = FactoryBot.aliases_for(attribute).include?(name)
  end
end

require_relative 'attribute/association'
require_relative 'attribute/dynamic'
require_relative 'attribute/sequence'
