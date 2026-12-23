# frozen_string_literal: true

module WebMock
  # Mixed into test cases by the framework integrations; also callable on the module itself.
  module API
    extend self

    COUNT_OPTIONS = %i[times at_least_times at_most_times].freeze

    def stub_request(method, uri) = StubRegistry.instance.register_request_stub(RequestStub.new(method, uri))
    alias stub_http_request stub_request

    def a_request(method, uri) = RequestPattern.new(method, uri)

    class << self
      alias request a_request
    end

    def assert_requested(*, &) = assert_request_requested(*pattern_and_options('assert_requested', *, &))

    def assert_not_requested(*, &)
      assert_request_not_requested(*pattern_and_options('assert_not_requested', *, &))
    end
    alias refute_requested assert_not_requested

    # A test framework's own `hash_including` wins, so mocks and stubs in one test agree.
    def hash_including(*args)
      defined?(super) ? super : Matchers::HashIncludingMatcher.new(expected_pairs(args))
    end

    def hash_excluding(*args)
      defined?(super) ? super : Matchers::HashExcludingMatcher.new(expected_pairs(args))
    end

    def remove_request_stub(stub) = StubRegistry.instance.remove_request_stub(stub)

    def reset_executed_requests! = RequestRegistry.instance.reset!

    # Every request since the last reset, in order.
    def executed_requests = RequestRegistry.instance.executed_requests

    private

    def pattern_and_options(caller_name, stub_or_method, *args, &block)
      if stub_or_method.is_a?(RequestStub)
        raise ArgumentError, "#{caller_name} with a stub object, doesn't accept blocks" if block

        return [stub_or_method, *args]
      end

      uri, options = args
      options ||= {}
      pattern = RequestPattern.new(stub_or_method, uri, options.except(*COUNT_OPTIONS))
      pattern.with(&block) if block
      [pattern, options]
    end

    def assert_request_requested(request, options = {})
      counts = options.values_at(*COUNT_OPTIONS)
      counts[0] = 1 if counts.none?
      verifier = RequestExecutionVerifier.new(request, *counts)
      AssertionFailure.failure(verifier.failure_message) unless verifier.matches?
    end

    def assert_request_not_requested(request, options = {})
      verifier = RequestExecutionVerifier.new(request, *options.values_at(*COUNT_OPTIONS))
      AssertionFailure.failure(verifier.failure_message_when_negated) unless verifier.does_not_match?
    end

    # `hash_including(:a, b: 1)`: :a present with any value, and b equal to 1.
    def expected_pairs(args)
      *keys, pairs = args.last.is_a?(Hash) ? args : [*args, {}]
      keys.to_h { |key| [key, Matchers::AnyArgMatcher.new(nil)] }.merge(pairs)
    end
  end
end
