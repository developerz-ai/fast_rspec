# frozen_string_literal: true

module WebMock
  # "/users" and "/users/" are different URLs, and hard to tell apart in a list.
  module TrailingSlashHint
    DIFFERENT = 'so they are different URLs.'
    STUB_HINTS = {
      added: "Hint: the request URL ends with a slash and the URL of this stub doesn't, #{DIFFERENT}",
      removed: "Hint: the URL of this stub ends with a slash and the request URL doesn't, #{DIFFERENT}"
    }.freeze
    EXPECTATION_HINTS = {
      added: 'Hint: a request was made to the expected URL with a slash at the end, which is a different URL.',
      removed: 'Hint: a request was made to the expected URL without the slash at the end, which is a different URL.'
    }.freeze

    module_function

    # :added when the request has a slash the pattern has not, :removed for the reverse, else nil.
    def difference(request_pattern, signature)
      PatternParts.of(request_pattern)&.each do |part|
        next unless part.uri_pattern.is_a?(URIStringPattern) && part.method_pattern.matches?(signature.method)

        difference = part.uri_pattern.trailing_slash_difference(signature.uri)
        return difference if difference
      end
      nil
    end
  end
end
