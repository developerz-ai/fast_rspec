# frozen_string_literal: true

module RSpec
  module Expectations
    OBJECT_PREPARER = ->(object) { Matchers::Composable.surface_descriptions_in(object) }
    private_constant :OBJECT_PREPARER

    class << self
      def differ
        Support::Differ.new(object_preparer: OBJECT_PREPARER, color: Matchers.configuration.color?)
      end

      # Raises, or hands to `aggregate_failures`, a failure with a diff where that helps.
      def fail_with(message, expected = nil, actual = nil)
        unless message
          raise ArgumentError, 'Failure message is nil. Does your matcher define the ' \
                               'appropriate failure_message[_when_negated] method to return a string?'
        end

        unless expected.nil? || (actual.nil? && !(Matchers::MultiMatcherDiff === expected))
          message = Matchers::MultiMatcherDiff.from(expected, actual).message_with_diff(message, differ)
        end
        Support.notify_failure(ExpectationNotMetError.new(message))
      end
    end
  end
end
