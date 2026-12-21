# frozen_string_literal: true

require 'rails/generators/generated_attribute'

module Rails
  module Generators
    class GeneratedAttribute
      # The element a scaffolded form renders for the attribute.
      def input_type = type == :text ? 'textarea' : 'input'
    end
  end
end
