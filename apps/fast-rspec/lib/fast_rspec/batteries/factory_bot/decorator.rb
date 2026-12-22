# frozen_string_literal: true

module FactoryBot
  # Forwards everything it does not define to its component.
  class Decorator < ::BasicObject
    undef_method :==

    def initialize(component)
      @component = component
    end

    def send(...) = __send__(...)

    # `respond_to?` is forwarded like any other call, so there is nothing to report here.
    def method_missing(...) = @component.__send__(...) # rubocop:disable Style/MissingRespondToMissing
  end
end

require_relative 'decorator/attribute_hash'
require_relative 'decorator/constructor_scope'
require_relative 'decorator/disallows_duplicates_registry'
