# frozen_string_literal: true

module WebMock
  # Declared headers must be present; extra request headers are fine unless none were declared.
  class HeadersPattern
    def initialize(pattern)
      @pattern = Util::Headers.normalize_headers(pattern) || {}
    end

    def matches?(headers)
      return headers.nil? || headers.empty? if @pattern.empty?
      return false if headers.nil?

      # rubocop:disable-next Style/CaseEquality -- Regexps match too
      @pattern.all? { |name, value| headers.key?(name) && value === headers[name] }
    end

    def to_s = Util::Headers.sorted_headers_string(@pattern)

    def pp_to_s = Util::Headers.pp_headers_string(@pattern)
  end
end
