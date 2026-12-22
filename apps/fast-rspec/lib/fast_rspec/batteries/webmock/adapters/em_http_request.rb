# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class EmHttpRequestAdapter < HttpLibAdapter
      OriginalHttpClient = ::EventMachine::HttpClient
      OriginalHttpConnection = ::EventMachine::HttpConnection

      adapter_for :em_http_request

      class << self
        def enable!
          share_constants(OriginalHttpClient, ::EventMachine::WebMockHttpClient)
          install(::EventMachine::WebMockHttpConnection, ::EventMachine::WebMockHttpClient)
        end

        def disable! = install(OriginalHttpConnection, OriginalHttpClient)

        def build_webmock_response(client)
          header = client.response_header
          response([header.status, header.http_reason], header.raw || {}, client.response) # without its CONTENT_TYPE
        end

        # The bytes a server would send; em-http parses them as it does any response.
        def raw_response(response)
          headers = (response.headers || {}).dup
          headers.delete('Transfer-Encoding') if /chunked/i.match?(headers['Transfer-Encoding'].to_s)
          headers['Content-Length'] ||= response.body.bytesize
          lines = ["HTTP/1.1 #{response.status[0]} #{response.status[1]}", *header_lines(headers)]
          "#{lines.join("\r\n")}\r\n\r\n".b << response.body.b
        end

        private

        def header_lines(headers)
          headers.flat_map do |name, value|
            values = name == 'Set-Cookie' ? Array(value) : [Array(value).join(', ')]
            values.map { |line| "#{name}: #{line}" }
          end
        end

        def install(connection, client)
          replace_constant(::EventMachine, :HttpConnection, connection)
          replace_constant(::EventMachine, :HttpClient, client)
        end
      end
    end
  end
end

module EventMachine # rubocop:disable Style/OneClassPerFile -- upstream's names for them
  class WebMockHttpConnection < WebMock::HttpLibAdapters::EmHttpRequestAdapter::OriginalHttpConnection
    # The first request of a connection opens it; a stubbed one gets a connection to nowhere.
    def activate_connection(client)
      return super unless client.webmock_answer

      post_init
      HttpStubConnection.new(object_id).parent = self
      finalize_request(client)
      @conn.set_deferred_status(:succeeded)
    end

    def drop_client = @clients.shift
  end

  class WebMockHttpClient < WebMock::HttpLibAdapters::EmHttpRequestAdapter::OriginalHttpClient
    ADAPTER = WebMock::HttpLibAdapters::EmHttpRequestAdapter
    private_constant :ADAPTER

    def uri = @req.uri

    def get_response_cookie(name)
      Array(response_header.cookie).find { |cookie| cookie.start_with?(name.to_s) }&.split('=', 2)&.at(1)
    end

    # Asked once per request, whether by the connection or on sending; redirects ask again.
    def webmock_answer
      @webmock_answer ||= [ADAPTER.answer(request_signature)]
      @webmock_answer.first
    end

    def request_signature = @request_signature ||= build_request_signature

    def connection_completed
      @state = :response_header
      send_request(*processed_request)
    end

    def send_request(head, body)
      stubbed = webmock_answer
      return super unless stubbed

      ADAPTER.stubbed(request_signature, stubbed)
      EventMachine.next_tick { receive_stubbed(stubbed) }
    end

    def unbind(reason = nil)
      ADAPTER.performed(request_signature) { ADAPTER.build_webmock_response(self) } unless webmock_answer
      @webmock_answer = @request_signature = @processed_request = nil
      super
    end

    private

    def receive_stubbed(stubbed)
      if stubbed.should_timeout
        @conn.drop_client
        return on_error(Errno::ETIMEDOUT)
      end

      stubbed.raise_error_if_any
      @conn.receive_data(ADAPTER.raw_response(stubbed))
      succeed(self)
    end

    # Middleware may count or sign requests, so it runs once even though the signature needs its
    # result before the request is sent.
    def processed_request
      @processed_request ||= @conn.middleware.inject([build_request, @req.body]) do |(head, body), middleware|
        middleware.respond_to?(:request) ? middleware.request(self, head, body) : [head, body]
      end
    end

    def build_request_signature
      head, body = processed_request
      head = head.dup
      credentials = head['Authorization'] || head['authorization']
      if credentials.is_a?(Array)
        head.delete('authorization')
        head['Authorization'] = WebMock::Util::Headers.basic_auth_header(*credentials)
      end
      uri = @req.uri.dup
      uri.query = encode_query(@req.uri, @req.query)[/\?(.*)/, 1]
      serialized_body = WebMock::Util::UploadBody.sent(body, head)
      WebMock::RequestSignature.new(@req.method, uri.to_s, body: signature_body(body), serialized_body:, headers: head)
    end

    def signature_body(body)
      return form_encode_body(body) if body.is_a?(Hash)

      body || (@req.file && File.read(@req.file))
    end
  end
end
