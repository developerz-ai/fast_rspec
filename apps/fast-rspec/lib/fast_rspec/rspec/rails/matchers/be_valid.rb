# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # Takes the place of RSpec's own `be_valid`, a mere predicate, to show the errors.
      class BeValid < BaseMatcher
        def initialize(*context) # rubocop:disable Lint/MissingSuper -- there is no expected value
          @context = context
        end

        def matches?(actual)
          @actual = actual
          actual.valid?(*@context)
        end

        def description = 'be valid'

        def failure_message
          message = "expected #{actual.inspect} to be valid"
          return message unless errors?

          errors = actual.errors
          errors = errors.full_messages if errors.respond_to?(:full_messages)
          "#{message}, but got errors: #{errors.join(', ')}"
        end

        def failure_message_when_negated = "expected #{actual.inspect} not to be valid"

        private

        # Not every object with a `valid?` reports errors the way ActiveModel does.
        def errors? = actual.respond_to?(:errors) && actual.method(:errors).arity < 1
      end

      # Arguments go to `valid?`: `be_valid(:publish)` validates in that context.
      def be_valid(*) = BeValid.new(*)
    end
  end
end
