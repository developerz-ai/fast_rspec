# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      class BeANewRecord < BaseMatcher
        def match(_expected, actual) = actual.new_record?

        def failure_message = "expected #{actual.inspect} to be a new record, but was persisted"

        def failure_message_when_negated = "expected #{actual.inspect} to be persisted, but was a new record"
      end

      # Passes for a record that has not been saved.
      def be_new_record = BeANewRecord.new
    end
  end
end
