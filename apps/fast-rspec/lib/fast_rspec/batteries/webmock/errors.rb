# frozen_string_literal: true

module WebMock
  # An Exception, not a StandardError, so application code that rescues and retries HTTP
  # failures cannot swallow it.
  class NetConnectNotAllowedError < Exception # rubocop:disable Lint/InheritException -- upstream's contract
    def initialize(request_signature)
      snippet = RequestSignatureSnippet.new(request_signature)
      super([
        "#{reason} Unregistered request: #{request_signature}",
        selenium_hint(request_signature),
        snippet.stubbing_instructions,
        snippet.request_stubs,
        '=' * 60
      ].compact.join("\n\n"))
    end

    private

    def reason
      "Real HTTP connections #{'to this destination ' if Config.instance.allow_net_connect}are disabled."
    end

    # Unless it is on that list already, or blocked on purpose.
    def selenium_hint(request_signature)
      config = Config.instance
      return if !WebMock.show_stubbing_instructions? || config.allow_net_connect
      return if Array(config.allow).flatten.include?(:selenium) || !WebMock.selenium_request?(request_signature)

      'Hint: to allow real Selenium driver requests, include :selenium in your allow list, ' \
        'e.g. WebMock.disable_net_connect!(allow: :selenium)'
    end
  end

  class Deprecation
    def self.warning(message) = warn("WebMock deprecation warning: #{message}")
  end
end
