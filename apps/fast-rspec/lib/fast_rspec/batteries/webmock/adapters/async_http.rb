# frozen_string_literal: true

require 'async/http'

module WebMock
  module HttpLibAdapters
    class AsyncHttpClientAdapter < HttpLibAdapter
      OriginalAsyncHttpClient = ::Async::HTTP::Client

      adapter_for :async_http_client

      # The far end of a connection that never leaves the process. Stubbed responses travel through
      # async-http's own server and protocol code, so they look exactly like real ones.
      class StubEndpoint
        # Set by async-http from the body; a stub's own values would contradict them.
        FRAMING = %w[content-length transfer-encoding].freeze
        ID = 'x-webmock-request-id'

        attr_reader :scheme, :authority, :protocol

        def initialize(scheme, authority, protocol)
          @scheme = scheme
          @authority = authority
          @protocol = protocol
          @responses = {}
          @last_id = 0
        end

        def expect(request, response)
          id = (@last_id += 1).to_s
          @responses[id] = response
          request.headers.add(ID, id)
          yield
        ensure
          @responses.delete(id)
          request.headers.extract([ID])
        end

        def connect
          near, far = Socket.pair(Socket::AF_UNIX, Socket::SOCK_STREAM).each do |socket|
            socket.define_singleton_method(:alpn_protocol) { nil } # no TLS here, so nothing was negotiated
          end
          Async(transient: true) { ::Async::HTTP::Server.new(self, self).accept(far, far.remote_address) }
          near
        end

        # The server's application.
        def call(request)
          request.read
          stubbed = @responses.fetch(Array(request.headers[ID]).first)
          headers = (stubbed.headers || {}).except(*FRAMING.map { |name| Util::Headers.normalize_name(name) })
          fields = headers.flat_map { |name, values| Array(values).map { |value| [name, value] } }
          ::Protocol::HTTP::Response[stubbed.status[0], fields, stubbed.body]
        end

        def inspect = "#<#{self.class} #{scheme}://#{authority} protocol=#{protocol}>"
        alias to_s inspect
      end

      class << self
        def enable! = replace_constant(::Async::HTTP, :Client, ::Async::HTTP::WebMockClientWrapper)

        def disable! = replace_constant(::Async::HTTP, :Client, OriginalAsyncHttpClient)

        # protocol-http1 0.40 moved these to protocol-http.
        def status_descriptions
          return ::Protocol::HTTP1::Reason::DESCRIPTIONS if defined?(::Protocol::HTTP1::Reason)

          ::Protocol::HTTP::Status::DESCRIPTIONS
        end

        # Reads the body, which can only be read once, and puts a copy back.
        def buffer(message)
          message.read.tap { |body| message.body = ::Protocol::HTTP::Body::Buffered.wrap(body) }
        end

        def build_webmock_response(real)
          response([real.status, status_descriptions[real.status]], group(real.headers), buffer(real))
        end

        # From the raw fields: Headers#to_h parses values, which fails for some and loses others.
        def group(headers)
          headers.each.with_object({}) do |(name, value), grouped|
            (grouped[name.downcase] ||= []) << value unless value.nil?
          end
        end
      end
    end
  end
end

module Async # rubocop:disable Style/OneClassPerFile -- upstream's name for it
  module HTTP
    class WebMockClientWrapper < WebMock::HttpLibAdapters::AsyncHttpClientAdapter::OriginalAsyncHttpClient
      ADAPTER = WebMock::HttpLibAdapters::AsyncHttpClientAdapter
      private_constant :ADAPTER

      def initialize(endpoint, protocol: endpoint.protocol, scheme: endpoint.scheme, authority: endpoint.authority,
                     **options)
        super
        @stub_endpoint = ADAPTER::StubEndpoint.new(scheme, authority, protocol)
        @stub_client = ADAPTER::OriginalAsyncHttpClient.new(@stub_endpoint)
      end

      def call(request)
        request.scheme ||= scheme
        request.authority ||= authority
        signature = build_request_signature(request)
        stubbed = ADAPTER.answer(signature)
        return replay(request, signature, stubbed) if stubbed

        super.tap { |real| ADAPTER.performed(signature) { ADAPTER.build_webmock_response(real) } }
      end

      def close
        super
        @stub_client.close
      end

      private

      def replay(request, signature, stubbed)
        stubbed.raise_error_if_any
        raise Async::TimeoutError, 'WebMock timeout error' if stubbed.should_timeout

        response = @stub_endpoint.expect(request, stubbed) { @stub_client.call(request) }
        ADAPTER.stubbed(signature, stubbed)
        response
      end

      def build_request_signature(request)
        WebMock::RequestSignature.new(request.method, "#{request.scheme}://#{request.authority}#{request.path}",
                                      headers: ADAPTER.group(request.headers), body: ADAPTER.buffer(request))
      end
    end
  end
end
