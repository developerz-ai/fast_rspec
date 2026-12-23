# frozen_string_literal: true

require_relative 'request_execution_verifier'

module WebMock
  # Counts, messages and description shared by both kinds of expectation.
  module CountingMatcher
    def once = times(1)

    def twice = times(2)

    def times(count)
      @verifier.expected_times_executed = count.to_i
      self
    end

    def at_least_once = at_least_times(1)

    def at_least_twice = at_least_times(2)

    def at_least_times(count)
      @verifier.at_least_times_executed = count.to_i
      self
    end

    def at_most_once = at_most_times(1)

    def at_most_twice = at_most_times(2)

    def at_most_times(count)
      @verifier.at_most_times_executed = count.to_i
      self
    end

    def failure_message = @verifier.failure_message

    def failure_message_when_negated = @verifier.failure_message_when_negated
    alias negative_failure_message failure_message_when_negated

    def description = @verifier.description
  end

  # expect(WebMock).to have_requested(:get, 'www.example.com').with(body: 'abc').twice
  class WebMockMatcher
    include CountingMatcher

    def initialize(method, uri)
      @verifier = RequestExecutionVerifier.new(RequestPattern.new(method, uri))
    end

    def with(options = {}, &)
      @verifier.request_pattern.with(options, &)
      self
    end

    def matches?(_webmock) = @verifier.matches?

    def does_not_match?(_webmock) = @verifier.does_not_match?
  end

  # expect(stub_or_a_request).to have_been_requested.with(body: 'abc').once
  class RequestPatternMatcher
    include CountingMatcher

    ANY_URI = // # a lambda would keep the bodies from being compared, see PatternParts
    private_constant :ANY_URI

    # The subject narrowed by the expectation's own conditions; the subject itself is not changed.
    class Narrowed
      ANYTHING = RequestPattern.new(:any, ANY_URI).to_s.freeze

      attr_reader :patterns

      def initialize(pattern, conditions)
        @patterns = [pattern, conditions]
      end

      def matches?(signature) = @patterns.all? { |pattern| pattern.matches?(signature) }

      def to_s = "#{@patterns.first} (only requests#{@patterns.last.to_s.delete_prefix(ANYTHING)})"
    end
    private_constant :Narrowed

    def initialize
      @verifier = RequestExecutionVerifier.new
      @conditions = nil
    end

    def with(options = {}, &)
      (@conditions ||= RequestPattern.new(:any, ANY_URI)).with(options, &)
      self
    end

    def matches?(pattern)
      @verifier.request_pattern = narrow(pattern)
      @verifier.matches?
    end

    def does_not_match?(pattern)
      @verifier.request_pattern = narrow(pattern)
      @verifier.does_not_match?
    end

    private

    def narrow(pattern) = @conditions ? Narrowed.new(pattern, @conditions) : pattern
  end

  module Matchers
    def have_been_made = RequestPatternMatcher.new

    def have_been_requested = RequestPatternMatcher.new

    def have_not_been_made = RequestPatternMatcher.new.times(0)

    def have_requested(method, uri) = WebMockMatcher.new(method, uri)

    def have_not_requested(method, uri) = WebMockMatcher.new(method, uri).times(0)
  end
end
