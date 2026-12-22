# frozen_string_literal: true

module WebMock
  # Why a request's body does not match the one a stub or an assertion declares: field by field for
  # JSON, line by line for other text.
  class RequestBodyDiff
    # In a failed assertion more than this says less than the list of requests it takes the place of.
    MAX_VALUES = 127
    MAX_LENGTH = 2000
    UNREADABLE = Object.new.freeze
    private_constant :UNREADABLE

    def initialize(request_signature, request_stub)
      @request_signature = request_signature
      @request_stub = request_stub
    end

    # What to change in the request's JSON to get the stub's: ['-', path, value], ['+', path, value]
    # and ['~', path, request value, stub value].
    def body_diff
      actual, expected = json_bodies
      actual.equal?(UNREADABLE) ? {} : comparison.changes(actual, expected)
    end

    def formatted
      actual, expected = json_bodies
      return text_diff if actual.equal?(UNREADABLE)

      JsonDiffText.new(comparison, expected, actual).to_s
    end

    # Nil when the difference is not in the body, or cannot be shown in a few lines.
    def formatted_for_expectation
      body = declared_body
      return if [{}, []].include?(body) || JsonDiffText.matchers?(body)

      text = formatted unless json_bodies.any? { |json| values_in(json) > MAX_VALUES }
      text if text && text.length <= MAX_LENGTH
    end

    private

    attr_reader :request_signature, :request_stub # webmock-twirp reads them

    def declared_body = request_stub.request_pattern&.body_pattern&.pattern

    # What a string declares has to match to the byte, so 1 and 1.0 differ there.
    def comparison = JsonComparison.new(exact: declared_body.is_a?(String))

    def json_bodies
      body = declared_body
      return [UNREADABLE] * 2 unless request_signature.json_headers?

      bodies = [parse(request_signature.serialized_body),
                body.is_a?(Hash) || body.is_a?(Array) ? body : parse(body)]
      bodies.any? { |json| json.equal?(UNREADABLE) } ? [UNREADABLE] * 2 : bodies
    end

    def parse(body)
      body.is_a?(String) ? Util::Parsers::JSON.parse(body) : UNREADABLE
    rescue Util::Parsers::ParseError
      UNREADABLE
    end

    def text_diff
      return if request_signature.json_headers?

      TextBodyDiff.new(declared_body, request_signature.serialized_body, request_signature.content_type).to_s
    end

    def values_in(json)
      case json
      when Hash then json.each_value.sum { |value| values_in(value) }
      when Array then json.sum { |value| values_in(value) }
      else 1
      end
    end
  end
end
