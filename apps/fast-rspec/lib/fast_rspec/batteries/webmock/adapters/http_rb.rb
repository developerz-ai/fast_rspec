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

          super.tap do |real|
            HttpRbAdapter.performed(signature) { HttpRbAdapter.build_webmock_response(real, options) }
          end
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
          body = ''.b
          encoding = nil
          # Each part is used up here: a stream or form is read into the same string over and over.
          request.body.each do |part|
            encoding ||= part.encoding
            body << part.b
          end
          body.force_encoding(encoding) if encoding
          RequestSignature.new(request.verb, request.uri.to_s, headers: request.headers.to_h, body:)
        end

        # Instrumentation sees a stubbed request as it does a real one. An instrumenter need not
        # yield, or return what was yielded.
        def replay(stubbed, signature, request, options)
          response = nil
          exchange = lambda do |_request = request|
            response = wrapped_response(stubbed, signature, request, options)
          end
          around = instrumentations(options).select { |feature| feature.respond_to?(:around_request) }
          around.inject(exchange) { |inner, feature| -> { feature.around_request(request) { inner.call } } }.call
          response || exchange.call
        end

        # Reading the body to report it uses it up, so the response gets a fresh one.
        def build_webmock_response(real, options)
          body = real.body
          inflated = inflated?(body, options)
          text = body.to_s
          headers = real.headers.to_h
          headers = headers_of_inflated(headers, text) if inflated && !text.empty?
          response([real.status.to_i, real.reason], headers, text).tap do |response|
            real.instance_variable_set(:@body, streaming_body(response.body))
          end
        end

        private

        def wrapped_response(stubbed, signature, request, options)
          raise_error_of(stubbed, request, options)
          stubbed(signature, stubbed)
          features = options.features.values
          features = features.reverse if KEYWORDS
          features.inject(build_response(stubbed, request)) { |response, feature| feature.wrap_response(response) }
        end

        # Errors of the connection are what the features hear of.
        def raise_error_of(stubbed, request, options)
          raise ::HTTP::TimeoutError, "connection error: #{Errno::ETIMEDOUT.new}" if stubbed.should_timeout

          stubbed.raise_error_if_any
        rescue ::HTTP::Error => e
          instrumentations(options).each { |feature| feature.on_error(request, e) if feature.respond_to?(:on_error) }
          raise
        end

        def instrumentations(options)
          return [] unless defined?(::HTTP::Features::Instrumentation)

          options.features.values.grep(::HTTP::Features::Instrumentation)
        end

        # Whether auto_inflate has unpacked the body, while the headers still describe what came over
        # the wire. Another feature on top may have packed it again, so only http.rb's own classes
        # are trusted.
        def inflated?(body, options)
          return false unless defined?(::HTTP::Features::AutoInflate) && defined?(::HTTP::Response::Inflater)
          return false unless options.features.values.any? { |feature| of?(::HTTP::Features::AutoInflate, feature) }
          return false unless of?(::HTTP::Response::Body, body)

          stream = body.instance_variable_get(:@stream)
          stream = stream.instance_variable_get(:@stream) if stream.class.name == 'HTTP::Features::Logging::BodyLogger' # rubocop:disable Style/ClassEqualityComparison -- 6.0 has it
          of?(::HTTP::Response::Inflater, stream)
        end

        def of?(type, object) = Util::NestedMatchers.class_of(object).equal?(type)

        def headers_of_inflated(headers, text)
          headers.to_h { |name, value| [name, name.casecmp?('Content-Length') ? text.bytesize.to_s : value] }
                 .reject { |name, _| name.casecmp?('Content-Encoding') }
        end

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
