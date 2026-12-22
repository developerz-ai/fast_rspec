# frozen_string_literal: true

module FactoryBot
  module Strategy
    # Nothing at all; what attributes_for does with associations.
    class Null
      def association(_runner) = nil
      def result(_evaluation) = nil
      def to_sym = :null
    end
  end
end
