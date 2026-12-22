# frozen_string_literal: true

require 'pp'

module WebMock
  # The parts of NetConnectNotAllowedError's message that help fix it.
  class RequestSignatureSnippet
    attr_reader :request_signature, :request_stub

    def initialize(request_signature)
      @request_signature = request_signature
      @request_stub = RequestStub.from_request_signature(request_signature)
    end

    def stubbing_instructions
      return unless WebMock.show_stubbing_instructions?

      "You can stub this request with the following snippet:\n\n#{StubRequestSnippet.new(request_stub)}"
    end

    def request_stubs
      stubs = StubRegistry.instance.request_stubs
      return if stubs.empty?

      "registered request stubs:\n#{stubs.map { |stub| describe(stub) }.join}"
    end

    private

    def describe(stub)
      text = "\n#{StubRequestSnippet.new(stub).to_s(false)}"
      return text unless WebMock.show_body_diff?

      diff = RequestBodyDiff.new(request_signature, stub).body_diff
      text += "\n\nBody diff:\n #{PP.pp(diff, +'')}" unless diff.empty?
      text += "\n\n#{JsonBodyHint::STUB_HINT}\n" if JsonBodyHint.applies?(stub.request_pattern, request_signature)
      text
    end
  end
end
