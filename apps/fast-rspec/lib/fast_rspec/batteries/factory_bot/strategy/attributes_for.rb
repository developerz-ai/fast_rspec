# frozen_string_literal: true

module FactoryBot
  module Strategy
    # A hash of attributes; associations are left out.
    class AttributesFor
      def association(runner) = runner.run(:null)
      def result(evaluation) = evaluation.hash
      def to_sym = :attributes_for
    end
  end
end
