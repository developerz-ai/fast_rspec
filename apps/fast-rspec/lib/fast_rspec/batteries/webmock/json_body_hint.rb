# frozen_string_literal: true

module WebMock
  # Two ways to miss a JSON body that are hard to see. A body declared as a string has to match to
  # the byte, so key order and whitespace count; and a request whose body is no valid JSON matches
  # no hash.
  module JsonBodyHint
    ADVICE = 'A body declared as a string must match exactly. To match it as JSON, ' \
             'declare it as a hash, for example with(body: JSON.parse(json_string)).'
    STUB_HINT = 'Hint: the request body is the same JSON as the body of this stub, ' \
                "but formatted differently, for example with keys in another order. #{ADVICE}".freeze
    EXPECTATION_HINT = 'Hint: a request was made with the same JSON body as expected, ' \
                       "but formatted differently, for example with keys in another order. #{ADVICE}".freeze
    INVALID_JSON_HINTS = {
      stub: "Hint: the request body isn't valid JSON (%s), so a stub above with a body declared as a hash, " \
            "an array, hash_including or hash_excluding can't match it.",
      expectation: "Hint: a request was made with a body that isn't valid JSON (%s), so it can't match the " \
                   'expected body.'
    }.freeze
    INVALID_JSON_ADVICE = 'WebMock 4.0 and later read JSON request bodies only with JSON.parse, while earlier ' \
                          "versions also matched some bodies that aren't valid JSON, such as {a: 1}."
    MAX_ERROR = 100

    class << self
      # Whether the pattern would match if its body, a string, were compared as JSON.
      def applies?(request_pattern, signature)
        parts = PatternParts.of(request_pattern)
        return false unless parts&.none?(&:with_block)

        declaring = PatternParts.with_body(parts)
        return false unless declaring && same_json?(declaring.body_pattern.pattern, signature)

        matches_otherwise?(request_pattern, signature)
      end

      # Nil unless the body being no valid JSON is what keeps one of the patterns from matching.
      def invalid_json_hint(request_patterns, signature, kind)
        request_patterns = request_patterns.select { |pattern| declares_json?(pattern) }
        error = invalid_json_error(signature) if request_patterns.any?
        return unless error && request_patterns.any? { |pattern| matches_otherwise?(pattern, signature) }

        "#{format(INVALID_JSON_HINTS.fetch(kind), error)} #{INVALID_JSON_ADVICE}"
      end

      def expectation_hint(request_pattern, signature)
        return EXPECTATION_HINT if applies?(request_pattern, signature)

        invalid_json_hint([request_pattern], signature, :expectation)
      end

      private

      def same_json?(expected, signature)
        actual = signature.serialized_body
        return false unless expected.is_a?(String) && actual.is_a?(String) && expected != actual
        return false unless signature.json_headers?

        expected = ::JSON.parse(expected) # as the advice has it
        # eql?, because 1 and 1.0 are different JSON.
        (expected.is_a?(Hash) || expected.is_a?(Array)) && expected.eql?(Util::Parsers::JSON.parse(actual))
      rescue ::JSON::JSONError, EncodingError, Util::Parsers::ParseError
        false
      end

      def matches_otherwise?(pattern, signature)
        parts = PatternParts.of(pattern)
        PatternParts.same_endpoint?(parts, signature) && PatternParts.same_headers?(parts, signature)
      end

      def declares_json?(pattern)
        parts = PatternParts.of(pattern)
        body = PatternParts.with_body(parts)&.body_pattern if parts&.none?(&:with_block)
        body&.parsed? && !body.matches_everything?
      end

      # The parser's reason in one short line.
      def invalid_json_error(signature)
        body = signature.serialized_body
        return unless signature.json_headers? && body.is_a?(String)

        Util::Parsers::JSON.parse(body)
        nil
      rescue Util::Parsers::ParseError => e
        shorten(e.message) unless e.cause.is_a?(::JSON::NestingError) || body.b.delete_prefix("\uFEFF".b).strip.empty?
      end

      def shorten(message)
        message = message.delete_prefix(Util::Parsers::JSON::ERROR_PREFIX).scrub('')
        message = message.sub(/\A\d+: /, '').gsub(/\s+/, ' ').strip # json's own source line
        message.length > MAX_ERROR ? "#{message[0, MAX_ERROR]}..." : message
      end
    end
  end
end
