# frozen_string_literal: true

module WebMock
  # Compares how often a request was made with how often it should have been.
  class RequestExecutionVerifier
    # RequestBodyDiff takes a stub, or whatever else has a request pattern.
    Declaration = Struct.new(:request_pattern)
    private_constant :Declaration

    attr_accessor :request_pattern, :expected_times_executed, :times_executed,
                  :at_least_times_executed, :at_most_times_executed

    def self.executed_requests_message
      "\n\nThe following requests were made:\n\n#{RequestRegistry.instance}\n#{'=' * 60}"
    end

    # rubocop:disable-next Metrics/ParameterLists -- upstream's signature
    def initialize(request_pattern = nil, expected = nil, at_least = nil, at_most = nil)
      @request_pattern = request_pattern
      @expected_times_executed = expected
      @at_least_times_executed = at_least
      @at_most_times_executed = at_most
    end

    def matches?
      count_requests
      if at_least_times_executed then times_executed >= at_least_times_executed
      elsif at_most_times_executed then times_executed <= at_most_times_executed
      else times_executed == (expected_times_executed || 1)
      end
    end

    def does_not_match?
      count_requests
      expected_times_executed ? times_executed != expected_times_executed : times_executed.zero?
    end

    def description = "request #{request_pattern} #{expectation || times(1)}"

    def failure_message
      text = "The request #{request_pattern} was expected to execute #{expectation || times(1)} " \
             "but it executed #{times(times_executed)}"
      # Matching more loosely only helps when too few requests matched.
      return text + self.class.executed_requests_message unless too_few?

      diff = body_diff
      return "#{text}\n\n#{diff}" if diff

      "#{text}#{hints.map { |hint| "\n\n#{hint}" }.join}#{self.class.executed_requests_message}"
    end

    def failure_message_when_negated
      "The request #{request_pattern} was not expected to execute #{"#{expectation} " if expectation}" \
        "but it executed #{times(times_executed)}#{self.class.executed_requests_message}"
    end

    private

    def count_requests
      @times_executed = RequestRegistry.instance.times_executed(request_pattern)
    end

    def expectation
      if at_least_times_executed then "at least #{times(at_least_times_executed)}"
      elsif at_most_times_executed then "at most #{times(at_most_times_executed)}"
      elsif expected_times_executed then times(expected_times_executed)
      end
    end

    def times(count) = "#{count} time#{'s' unless count == 1}"

    def recorded = RequestRegistry.instance.requested_signatures.hash.keys

    def hints = [json_body_hint, slash_hint].compact

    def json_body_hint
      return unless WebMock.show_body_diff?

      recorded.lazy.filter_map { |signature| JsonBodyHint.expectation_hint(request_pattern, signature) }.first
    end

    def slash_hint
      difference = recorded.lazy.filter_map do |signature|
        TrailingSlashHint.difference(request_pattern, signature)
      end.first
      TrailingSlashHint::EXPECTATION_HINTS[difference]
    end

    # In place of the list of requests, when just one was made to the expected endpoint and its body
    # tells why it did not count.
    def body_diff
      parts = PatternParts.comparable(request_pattern) if WebMock.show_body_diff?
      declaring = PatternParts.with_body(parts) if parts&.none?(&:with_block)
      return unless declaring

      candidates = recorded.select { |signature| PatternParts.same_endpoint?(parts, signature) }
      return unless candidates.one? && !JsonBodyHint.applies?(request_pattern, candidates.first)

      diff = RequestBodyDiff.new(candidates.first, Declaration.new(declaring)).formatted_for_expectation
      "Recorded #{describe(candidates.first, parts)}\n#{diff}" if diff
    end

    # The body is in the diff; the headers matter when some were asked for.
    def describe(signature, parts)
      return signature.to_s if parts.any?(&:headers_pattern)

      RequestSignature.new(signature.method, signature.uri).to_s
    end

    def too_few?
      return times_executed < at_least_times_executed if at_least_times_executed

      !at_most_times_executed && times_executed < (expected_times_executed || 1)
    end
  end
end
