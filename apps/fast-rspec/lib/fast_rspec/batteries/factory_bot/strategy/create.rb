# frozen_string_literal: true

module FactoryBot
  module Strategy
    # A saved instance.
    class Create
      def association(runner) = runner.run

      def result(evaluation)
        evaluation.notify(:before_build, nil)
        instance = evaluation.object
        evaluation.notify(:after_build, instance)
        evaluation.notify(:before_create, instance)
        evaluation.create(instance)
        evaluation.notify(:after_create, instance)
        instance
      end

      def to_sym = :create
    end
  end
end
