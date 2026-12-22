# frozen_string_literal: true

require 'json'

module WebMock
  # A body declared as a JSON string has to match to the byte. When key order or whitespace is all
  # that differs, failure messages say so.
  module JsonBodyHint
    ADVICE = 'A body declared as a string must match exactly. To match it as JSON, ' \
             'declare it as a hash, for example with(body: JSON.parse(json_string)).'
    STUB_HINT = 'Hint: the request body is the same JSON as the body of this stub, ' \
                "but formatted differently, for example with keys in another order. #{ADVICE}".freeze
    EXPECTATION_HINT = 'Hint: a request was made with the same JSON body as expected, ' \
                       "but formatted differently, for example with keys in another order. #{ADVICE}".freeze

    class << self
      # `request_pattern` may be a stub, or several patterns that all have to match. User code
      # (a `with` block) must not run while a failure message is being built, and callable URIs
      # run only once a hint is otherwise certain.
      def applies?(request_pattern, signature)
        patterns = parts(request_pattern)
        return false unless patterns.all? { |pattern| pattern.is_a?(RequestPattern) && !pattern.with_block }

        bodies = patterns.filter_map(&:body_pattern)
        bodies.size == 1 && same_json?(bodies.first.pattern, signature) &&
          patterns.all? { |pattern| rest_matches?(pattern, signature) }
      end

      private

      def parts(pattern)
        parts = pattern.respond_to?(:patterns) ? pattern.patterns : [pattern]
        parts.map { |part| part.is_a?(RequestStub) ? part.request_pattern : part }
      end

      def same_json?(expected, signature)
        actual = signature.body
        return false unless expected.is_a?(String) && actual.is_a?(String) && expected != actual
        return false unless signature.json_headers?

        expected = parse(expected)
        # eql?, because 1 and 1.0 are different JSON.
        (expected.is_a?(Hash) || expected.is_a?(Array)) && expected.eql?(parse(actual))
      end

      def rest_matches?(pattern, signature)
        pattern.method_pattern.matches?(signature.method) && pattern.uri_pattern.matches?(signature.uri) &&
          (pattern.headers_pattern.nil? || pattern.headers_pattern.matches?(signature.headers))
      end

      def parse(text)
        ::JSON.parse(text)
      rescue ::JSON::JSONError, EncodingError
        nil
      end
    end
  end
end
