# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      module ActionCable
        # Streams a subscription listens to: one in particular or, only negated, any.
        class HaveStream < BaseMatcher
          def matches?(subscription)
            raise ArgumentError, 'have_streams is used for negated expectations only' if any?

            streaming?(subscription)
          end

          def does_not_match?(subscription) = !streaming?(subscription)

          def failure_message = "expected to have #{expectation}"

          def failure_message_when_negated = "expected not to have #{expectation}"

          private

          def any? = !defined?(@expected)

          def streaming?(subscription)
            unless subscription.is_a?(::ActionCable::Channel::Base)
              raise ArgumentError, 'have_stream, have_stream_from and have_stream_for support ' \
                                   'expectations on subscription only'
            end

            @actual = subscription.respond_to?(:stream_names) ? subscription.stream_names : subscription.streams
            any? ? @actual.any? : @actual.any? { |stream| values_match?(expected, stream) }
          end

          def expectation
            any? ? 'any stream started' : "stream #{expected_formatted} started, but have #{actual_formatted}"
          end
        end
      end
    end
  end
end
