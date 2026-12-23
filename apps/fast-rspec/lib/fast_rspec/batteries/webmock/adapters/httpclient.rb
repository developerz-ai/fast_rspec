# frozen_string_literal: true

begin
  require 'jsonclient' # ships with httpclient, as a subclass that needs the same treatment
rescue LoadError
  nil
end

module WebMock
  module HttpLibAdapters
    class HTTPClientAdapter < HttpLibAdapter
      adapter_for :httpclient

      # Collects the headers a session adds on sending (Accept, User-Agent, Date).
      SessionHeaders = Struct.new(:header) do
        def http_version=(version); end
      end

      # A client's request filters run when the signature is built, as they may add headers. While
      # HTTPClient then sends the request, this keeps them from seeing it again.
      module OnceFiltered
        ResponseFilter = Struct.new(:original) do
          def filter_request(_request) = nil
          def filter_response(...) = original.filter_response(...)
        end

        # HTTPClient goes through them with one of these, depending on its version. Without a block they
        # give an enumerator, which comes back with one.
        def each
          return super unless block_given? && Thread.current[:webmock_request_filtered]

          super { |filter| yield ResponseFilter.new(filter) }
        end

        def collect
          return super unless block_given? && Thread.current[:webmock_request_filtered]

          [].tap { |results| each { |filter| results << yield(filter) } }
        end

        def reject
          return super unless block_given? && Thread.current[:webmock_request_filtered]

          super.map { |filter| ResponseFilter.new(filter) }
        end
      end

      # An async request that has been looked up, on its way to the thread that sends it.
      Prepared = Struct.new(:signature, :request)

      # Hands on an async response with a pipe of its own, and keeps what goes through it: the
      # caller may be reading while the response is still coming in.
      class RecordingConnection
        attr_reader :response

        def initialize(connection)
          @connection = connection
          @received = +''.b
        end

        def push(response)
          @response = response
          pipe = response.content
          pass_on(pipe) if pipe.respond_to?(:read)
          @connection.push(response)
        end

        # Everything, once the response is complete; nil when it did not come through a pipe.
        def received = @copying&.join && @received

        private

        def pass_on(pipe)
          reader, writer = IO.pipe(binmode: true)
          @response.http_body = ::HTTP::Message::Body.new.tap { |body| body.init_response(reader) }
          @copying = Thread.new do
            while (part = read_some(pipe))
              @received << part
              writer.write(part)
            end
          rescue Errno::EPIPE # the caller closed it
            nil
          ensure
            writer.close
          end
        end

        def read_some(pipe)
          pipe.readpartial(16_384)
        rescue EOFError
          nil
        end
      end

      # Both clients funnel every request through these three methods.
      module Interception
        def do_get_block(request, proxy, connection, &block)
          signature = build_request_signature(request)
          stubbed = HTTPClientAdapter.answer(signature)
          return replay(request, connection, signature, stubbed, &block) if stubbed

          received = +'' if block
          filtered { super(request, proxy, connection, &(collecting(received, block) if block)) }
          report(connection, signature, received)
        end

        # Only async requests get here, on a thread of their own.
        def do_get_stream(request, proxy, connection)
          return filtered { super } unless CallbackRegistry.any_callbacks?(:httpclient)

          recording = RecordingConnection.new(connection)
          filtered { super(request, proxy, recording) }
          HTTPClientAdapter.performed(Thread.current[:webmock_prepared].signature) do
            HTTPClientAdapter.build_webmock_response(recording.response, recording.received)
          end
        end

        # Stubs are looked up on the caller's thread, so an unregistered request raises there and
        # responses are handed out in the order the requests were made.
        def do_request_async(method, uri, query, body, header)
          request = create_request(method, uri, query, body, header)
          signature = build_request_signature(request)
          stubbed = HTTPClientAdapter.answer(signature)
          return replay_async(request, signature, stubbed) if stubbed

          super(method, uri, query, body, Prepared.new(signature, request))
        end

        private

        # The thread of an async request comes here with the header that `do_request_async` was given.
        def create_request(method, uri, query, body, header)
          return super unless header.is_a?(Prepared)

          Thread.current[:webmock_prepared] = header
          header.request
        end

        # A filter may send a request itself, for which the filters have to run.
        def filtered(already: true)
          before = Thread.current[:webmock_request_filtered]
          Thread.current[:webmock_request_filtered] = already
          yield
        ensure
          Thread.current[:webmock_request_filtered] = before
        end

        def collecting(received, block)
          lambda do |response, chunk|
            received << chunk
            block.call(response, chunk)
          end
        end

        # The response stays queued for the caller; the callbacks only get to look at it.
        def report(connection, signature, received = nil)
          response = connection.pop
          connection.push(response)
          HTTPClientAdapter.performed(signature) { HTTPClientAdapter.build_webmock_response(response, received) }
          response
        end

        def replay(request, connection, signature, stubbed, stream: false, &)
          response = HTTPClientAdapter.build_httpclient_response(stubbed, request.header, stream:, &)
          @request_filter.each { |filter| filter.filter_response(request, response) }
          connection.push(response)
          HTTPClientAdapter.stubbed(signature, stubbed)
          response
        end

        def replay_async(request, signature, stubbed)
          connection = ::HTTPClient::Connection.new
          connection.async_thread = Thread.new do
            replay(request, connection, signature, stubbed, stream: true)
          rescue Exception => e # rubocop:disable Lint/RescueException -- `pop` raises it for the caller
            connection.push(e)
          end
          connection
        end

        def build_request_signature(request)
          @request_filter.extend(OnceFiltered) unless @request_filter.is_a?(OnceFiltered)
          filtered(already: false) { @request_filter.each { |filter| filter.filter_request(request) } }
          signature_of(request)
        end

        def signature_of(request)
          uri = Util::URI.heuristic_parse(request.header.request_uri.to_s)
          queries = [uri.query, query_string(request.header.request_query)]
          queries.reject! { |query| query.nil? || query.empty? }
          uri.query = queries.join('&') if queries.any?
          headers = HTTPClientAdapter.group(request.header)
          RequestSignature.new(request.header.request_method, uri.to_s,
                               body: request.http_body.dump, headers: session_headers(uri).merge(headers))
        end

        def query_string(params)
          return params if params.nil? || params.is_a?(String)

          Util::QueryMapper.values_to_query(params, notation: Config.instance.query_values_notation)
        end

        def session_headers(uri)
          headers = ::HTTP::Message::Headers.new
          @session_manager.send(:open, uri).send(:set_header, SessionHeaders.new(headers))
          headers.all.to_h
        end
      end

      OriginalHttpClient = ::HTTPClient
      WebMockHTTPClient = Class.new(OriginalHttpClient) { prepend Interception }
      if defined?(::JSONClient)
        OriginalJsonClient = ::JSONClient
        WebMockJSONClient = Class.new(OriginalJsonClient) { prepend Interception }
      end

      class << self
        def enable! = install(:WebMockHTTPClient, :WebMockJSONClient)

        def disable! = install(:OriginalHttpClient, :OriginalJsonClient)

        def build_httpclient_response(stubbed, request_header, stream: false, &block)
          raise ::HTTPClient::TimeoutError if stubbed.should_timeout

          stubbed.raise_error_if_any
          body = stubbed.body
          response = ::HTTP::Message.new_response(stream ? StringIO.new(body) : body, request_header)
          response.header.init_response(stubbed.status[0])
          response.reason = stubbed.status[1]
          stubbed.headers&.each { |name, value| response.header.set(name, value) }
          block&.call(response, body) unless body.empty?
          response
        end

        def build_webmock_response(real, received = nil)
          response([real.status, real.reason], group(real.header), received || real.content)
        end

        def group(header) = header.all.group_by(&:first).transform_values { |fields| fields.map(&:last) }

        private

        def install(client, json_client)
          replace_constant(Object, :HTTPClient, const_get(client))
          replace_constant(Object, :JSONClient, const_get(json_client)) if const_defined?(:OriginalJsonClient)
        end
      end
    end
  end
end
