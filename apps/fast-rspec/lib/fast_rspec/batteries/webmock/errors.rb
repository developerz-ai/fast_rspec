# frozen_string_literal: true

module WebMock
  # An Exception, not a StandardError, so application code that rescues and retries HTTP
  # failures cannot swallow it.
  class NetConnectNotAllowedError < Exception # rubocop:disable Lint/InheritException -- upstream's contract
    def initialize(request_signature)
      snippet = RequestSignatureSnippet.new(request_signature)
      super([
        "Real HTTP connections are disabled. Unregistered request: #{request_signature}",
        snippet.stubbing_instructions,
        snippet.request_stubs,
        '=' * 60
      ].compact.join("\n\n"))
    end
  end

  class Deprecation
    def self.warning(message) = warn("WebMock deprecation warning: #{message}")
  end
end
