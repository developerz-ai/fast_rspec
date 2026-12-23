# frozen_string_literal: true

module RSpec
  # Remembers the thread's last expectation, which names examples written without a string.
  module Matchers
    NO_DESCRIPTION = <<~MESSAGE
      When you call a matcher in an example without a String, like this:

      specify { expect(object).to matcher }

      or this:

      it { is_expected.to matcher }

      RSpec expects the matcher to have a #description method. You should either
      add a String to the example this matcher is being used in, or give it a
      description method. Then you won't have to suffer this lengthy warning again.
    MESSAGE
    private_constant :NO_DESCRIPTION

    LastExpectation = Struct.new(:handler, :matcher)
    private_constant :LastExpectation

    class << self
      def last_matcher = last_expectation.matcher

      def last_matcher=(matcher)
        last_expectation.matcher = matcher
      end

      def last_expectation_handler = last_expectation.handler

      def last_expectation_handler=(handler)
        last_expectation.handler = handler
      end

      # Runs after every single expectation, hence one lookup for both.
      def remember_expectation(handler, matcher)
        last = last_expectation
        last.handler = handler
        last.matcher = matcher
      end

      def clear_generated_description
        remember_expectation(nil, nil)
      end

      def generated_description
        "#{last_expectation_handler.verb} #{last_description}" if last_expectation_handler
      end

      private

      def last_expectation
        thread = Thread.__fast_rspec_current
        thread.thread_variable_get(:__rspec_last_expectation) ||
          thread.thread_variable_set(:__rspec_last_expectation, LastExpectation.new)
      end

      def last_description
        last_matcher.respond_to?(:description) ? last_matcher.description : NO_DESCRIPTION
      end
    end
  end
end
