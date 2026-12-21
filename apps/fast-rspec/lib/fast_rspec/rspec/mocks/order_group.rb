# frozen_string_literal: true

require 'fast_rspec/rspec/support/mutex'

module RSpec
  module Mocks
    # Tracks a space's expectations and the messages it saw, to check `ordered`.
    class OrderGroup
      def initialize
        @expectations = []
        @invocations = []
        @invocations_mutex = Support::Mutex.new
        @index = 0
      end

      def register(expectation)
        @expectations << expectation
      end

      # An invocation compares equal to the expectations it matches.
      def invoked(message)
        @invocations_mutex.synchronize { @invocations << message }
      end

      def ready_for?(expectation) = remaining_expectations.find(&:ordered?) == expectation

      # Moves past the next ordered expectation and returns it.
      def consume
        offset = remaining_expectations.index(&:ordered?)
        return unless offset

        @index += offset + 1
        @expectations[@index - 1]
      end

      def handle_order_constraint(expectation)
        return unless expectation.ordered? && remaining_expectations.include?(expectation)
        return consume if ready_for?(expectation)

        expectation.raise_out_of_order_error
      end

      # For spies: compares what happened with the order in which it was asked about.
      def verify_invocation_order(expectation)
        expectation.raise_out_of_order_error unless invoked_expectations == expected_invocations
        true
      end

      def clear
        @index = 0
        @invocations_mutex.synchronize { @invocations.clear }
        @expectations.clear
      end

      def empty? = @expectations.empty?

      private

      def remaining_expectations = @expectations.drop(@index)

      def invoked_expectations
        @invocations_mutex.synchronize do
          @expectations.select { |expectation| expectation.ordered? && @invocations.include?(expectation) }
        end
      end

      def expected_invocations
        @invocations_mutex.synchronize do
          @invocations.filter_map { |message| @expectations.find { |expectation| message == expectation } }
        end
      end
    end
  end
end
