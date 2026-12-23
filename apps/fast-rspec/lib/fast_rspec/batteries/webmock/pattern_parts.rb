# frozen_string_literal: true

module WebMock
  # What the hints in failure messages need of a stub, a pattern, or several patterns that all have
  # to match. User code (a `with` block, a lambda) must not run while a message is being built, but for
  # what picks URIs: the hints about JSON ask it again, as WebMock 6.0.0 does.
  module PatternParts
    module_function

    # The request patterns, or nil when one is of another kind.
    def of(pattern)
      parts = pattern.respond_to?(:patterns) ? pattern.patterns : [pattern]
      parts = parts.map { |part| part.is_a?(RequestStub) ? part.request_pattern : part }
      parts if parts.all?(RequestPattern)
    end

    # Those that a diff of the bodies can be about.
    def comparable(pattern)
      parts = of(pattern)
      parts if parts&.none? { |part| part.uri_pattern.custom? }
    end

    # The part that declares a body, if exactly one does.
    def with_body(parts)
      declaring = parts.select(&:body_pattern)
      declaring.first if declaring.one?
    end

    def same_endpoint?(parts, signature)
      parts.all? do |part|
        part.method_pattern.matches?(signature.method) && part.uri_pattern.matches?(signature.uri)
      end
    rescue StandardError # of a lambda, which must not take the place of the message
      false
    end

    # A header pattern may not be comparable with the header at all.
    def same_headers?(parts, signature)
      parts.all? { |part| part.headers_match?(signature) }
    rescue ArgumentError, EncodingError
      false
    end
  end
end
