# frozen_string_literal: true

module WebMock
  # Compares how often a request was made with how often it should have been.
  class RequestExecutionVerifier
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
      "The request #{request_pattern} was expected to execute #{expectation || times(1)} " \
        "but it executed #{times(times_executed)}#{json_body_hint}#{self.class.executed_requests_message}"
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

    # Matching more loosely only helps when too few requests matched.
    def json_body_hint
      return unless WebMock.show_body_diff? && too_few?

      similar = RequestRegistry.instance.requested_signatures.select do |signature|
        JsonBodyHint.applies?(request_pattern, signature)
      end
      "\n\n#{JsonBodyHint::EXPECTATION_HINT}" unless similar.empty?
    end

    def too_few?
      return times_executed < at_least_times_executed if at_least_times_executed

      !at_most_times_executed && times_executed < (expected_times_executed || 1)
    end
  end
end
