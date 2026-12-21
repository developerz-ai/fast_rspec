# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class HttpRbAdapter < HttpLibAdapter
      adapter_for :http_rb

      # Response.new changed twice: `request` replaced `uri` in 5.0, and 6.0 takes keywords.
      MAJOR = ::HTTP::VERSION.to_i
      KEYWORDS = MAJOR >= 6
      TAKES_REQUEST = MAJOR >= 5

      # Reads a string the way a response body reads its connection.
      class Streamer
        def initialize(string, encoding: Encoding::BINARY)
          @io = StringIO.new(string)
          @encoding = encoding
        end

        def readpartial(size = nil, buffer = nil)
          chunk = @io.read(size || ::HTTP::Connection::BUFFER_SIZE, buffer)
          return chunk.force_encoding(@encoding) if chunk

          raise EOFError if KEYWORDS
        end

        def close = @io.close

        def finished_request? = @io.eof?

        def sequence_id = -1
      end

      module ClientInterception
        def perform(request, options)
          return super unless HttpRbAdapter.enabled?

          signature = HttpRbAdapter.build_request_signature(request)
          stubbed = HttpRbAdapter.answer(signature)
          return HttpRbAdapter.replay(stubbed, signature, request, options) if stubbed

          super.tap { |real| HttpRbAdapter.performed(signature) { HttpRbAdapter.build_webmock_response(real) } }
        end
      end
      ::HTTP::Client.prepend(ClientInterception)

      class << self
        def enabled? = @enabled

        def enable!
          @enabled = true
        end

        def disable!
          @enabled = false
        end

        def build_request_signature(request)
          parts = request.body.enum_for(:each).to_a
          body = +''
          parts.each { |part| body << part }
          body.force_encoding(parts.first.encoding) if parts.any?
          RequestSignature.new(request.verb, request.uri.to_s, headers: request.headers.to_h, body:)
        end

        def replay(stubbed, signature, request, options)
          raise ::HTTP::TimeoutError, "connection error: #{Errno::ETIMEDOUT.new}" if stubbed.should_timeout

          stubbed.raise_error_if_any
          stubbed(signature, stubbed)
          features = options.features.values
          features = features.reverse if KEYWORDS
          features.inject(build_response(stubbed, request)) { |response, feature| feature.wrap_response(response) }
        end

        # Reading the body to report it uses it up, so the response gets a fresh one.
        def build_webmock_response(real)
          response([real.status.to_i, real.reason], real.headers.to_h, real.body.to_s).tap do |response|
            real.instance_variable_set(:@body, streaming_body(response.body))
          end
        end

        private

        def build_response(stubbed, request)
          parts = { status: ::HTTP::Response::Status.new(stubbed.status.first), version: '1.1',
                    headers: stubbed.headers || {}, body: streaming_body(stubbed.body) }
          parts[TAKES_REQUEST ? :request : :uri] = TAKES_REQUEST ? request : request.uri
          KEYWORDS ? ::HTTP::Response.new(**parts) : ::HTTP::Response.new(parts)
        end

        def streaming_body(string)
          encoding = string.encoding
          ::HTTP::Response::Body.new(Streamer.new(string, encoding:), encoding:)
        end
      end
    end
  end
end
