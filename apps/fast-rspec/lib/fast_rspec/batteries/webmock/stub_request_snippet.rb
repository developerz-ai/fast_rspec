# frozen_string_literal: true

module WebMock
  # A stub as the Ruby code that declares it.
  class StubRequestSnippet
    def initialize(request_stub)
      @request_stub = request_stub
    end

    def body_pattern = request_pattern.body_pattern

    def to_s(with_response = true) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
      parts = ["stub_request(:#{request_pattern.method_pattern}, #{request_pattern.uri_pattern.to_ruby})"]
      parts << "  with(#{conditions.join(',')})" if conditions.any?
      parts << "  to_return(status: 200, body: \"#{'{}' if json_wanted?}\", headers: {})" if with_response
      parts.join(".\n")
    end

    private

    def request_pattern = @request_stub.request_pattern

    def conditions
      query = request_pattern.uri_pattern.query_to_ruby
      [
        ("\n    query: #{query}" if query),
        ("\n    body: #{body_pattern}" if body_pattern),
        ("\n    headers: #{request_pattern.headers_pattern.pp_to_s}" if request_pattern.headers_pattern)
      ].compact
    end

    # An empty body is not valid JSON, so suggesting one would only move the failure.
    def json_wanted? = request_pattern.headers_pattern&.matches?({ 'Accept' => 'application/json' })
  end
end
