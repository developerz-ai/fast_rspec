# frozen_string_literal: true

module FactoryBot
  # What a line of a factory block said; becomes attributes when the factory is compiled.
  class Declaration
    attr_reader :name

    def initialize(name, ignored = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream signature
      @name = name
      @ignored = ignored
    end

    def ==(other) = self.class == other.class && state == other.state

    protected

    attr_reader :ignored

    # Everything that makes two declarations the same.
    def state = [name, ignored]
  end
end

require_relative 'declaration/association'
require_relative 'declaration/dynamic'
require_relative 'declaration/implicit'
