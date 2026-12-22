# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class HaveAttributes < BaseMatcher
        attr_reader :respond_to_failed

        def initialize(expected)
          super
          @values = {}
          @respond_to_failed = false
          @negated = false
        end

        # The attributes, not the object: that is what the diff should show.
        def actual = @values

        def matches?(actual)
          @negated = false
          compare(actual, :all?)
        end

        def does_not_match?(actual)
          @negated = true
          compare(actual, :none?)
        end

        def description
          described = Support::ObjectFormatter.format(surface_descriptions_in(expected))
          improve_hash_formatting("have attributes #{described}")
        end

        def diffable? = !@respond_to_failed && !@negated

        def failure_message
          return respond_to_matcher.failure_message if respond_to_failed

          improve_hash_formatting("expected #{actual_formatted} to #{description} " \
                                  "but had attributes #{Support::ObjectFormatter.format(@values)}")
        end

        def failure_message_when_negated
          return respond_to_matcher.failure_message if respond_to_failed

          improve_hash_formatting("expected #{actual_formatted} not to #{description}")
        end

        private

        def compare(actual, quantifier)
          @actual = actual
          @respond_to_failed = !respond_to_matcher.matches?(actual)
          return false if respond_to_failed

          @values = expected.to_h { |name, _| [name, actual.__send__(name)] }
          expected.__send__(quantifier) { |name, value| values_match?(value, @values.fetch(name)) }
        end

        def respond_to_matcher
          @respond_to_matcher ||=
            RespondTo.new(*expected.keys).with(0).arguments.tap(&:ignoring_method_signature_failure!)
        end
      end
    end
  end
end
