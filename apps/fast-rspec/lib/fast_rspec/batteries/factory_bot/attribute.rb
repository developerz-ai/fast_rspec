# frozen_string_literal: true

module FactoryBot
  # A named value of a factory, computed by a block that runs on the evaluator.
  class Attribute
    attr_reader :name, :transient

    def initialize(name, transient)
      @name = name.to_sym
      @transient = transient
    end

    def to_proc = -> {}
    def association? = false
    def alias_for?(attribute) = FactoryBot.aliases_for(attribute).include?(name)
  end
end

require_relative 'attribute/association'
require_relative 'attribute/dynamic'
require_relative 'attribute/sequence'
