# frozen_string_literal: true

module FactoryBot
  module Strategy
    # An unsaved instance.
    class Build
      def association(runner) = runner.run

      def result(evaluation)
        evaluation.notify(:before_build, nil)
        instance = evaluation.object
        evaluation.notify(:after_build, instance)
        instance
      end

      def to_sym = :build
    end
  end
end
