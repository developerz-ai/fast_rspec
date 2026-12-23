# frozen_string_literal: true

module WebMock
  # The parts of NetConnectNotAllowedError's message that help fix it.
  class RequestSignatureSnippet
    attr_reader :request_signature, :request_stub

    def initialize(request_signature)
      @request_signature = request_signature
      @request_stub = RequestStub.from_request_signature(repeatable(request_signature))
    end

    def stubbing_instructions
      return unless WebMock.show_stubbing_instructions?

      "You can stub this request with the following snippet:\n\n#{StubRequestSnippet.new(request_stub)}"
    end

    def request_stubs
      stubs = StubRegistry.instance.request_stubs
      return if stubs.empty?

      hint = JsonBodyHint.invalid_json_hint(stubs, request_signature, :stub) if WebMock.show_body_diff?
      "registered request stubs:\n#{stubs.map { |stub| describe(stub) }.join}#{"\n\n#{hint}\n" if hint}"
    end

    private

    # A stub pasted into a test should match the next request too. The User-Agent names the client's
    # version, or Ruby's, and a boundary the client makes up is another one each time.
    def repeatable(signature)
      headers = signature.headers
      multipart = headers&.key?('Content-Type') && signature.boundary_generated
      return signature unless multipart || headers&.key?('User-Agent')

      headers = signature.headers_without_boundary if multipart
      body = signature.serialized_body unless multipart
      RequestSignature.new(signature.method, signature.uri, body:, headers: headers.except('User-Agent'))
    end

    def describe(stub)
      text = "\n#{StubRequestSnippet.new(stub).to_s(false)}"
      add_body_diff(stub, text) if WebMock.show_body_diff?
      [slash_hint(stub), json_hint(stub)].compact.each { |note| text << "\n\n#{note}" }
      text
    end

    # Of stubs for another method or URL the body is not what is wrong. webmock-twirp overrides it.
    def add_body_diff(stub, text)
      parts = PatternParts.comparable(stub)
      return unless parts && PatternParts.with_body(parts) && PatternParts.same_endpoint?(parts, request_signature)

      diff = RequestBodyDiff.new(request_signature, stub).formatted
      text << "\n\n#{diff}" if diff
    end

    def slash_hint(stub)
      difference = TrailingSlashHint.difference(stub, request_signature)
      "#{TrailingSlashHint::STUB_HINTS[difference]}\n" if difference
    end

    def json_hint(stub)
      return unless WebMock.show_body_diff? && JsonBodyHint.applies?(stub, request_signature)

      "#{JsonBodyHint::STUB_HINT}\n"
    end
  end
end
