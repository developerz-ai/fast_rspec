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

      # Both clients funnel every request through these three methods.
      module Interception
        def do_get_block(request, proxy, connection, &block)
          signature = build_request_signature(request)
          stubbed = HTTPClientAdapter.answer(signature)
          return replay(request, connection, signature, stubbed, &block) if stubbed

          received = +'' if block
          super(request, proxy, connection, &(collecting(received, block) if block))
          report(connection, signature, received)
        end

        # Only async requests get here, on a thread of their own.
        def do_get_stream(request, proxy, connection)
          signature = take_pending(request)
          HTTPClientAdapter.answer(signature = build_request_signature(request)) unless signature
          super
          report(connection, signature)
        end

        # Stubs are looked up on the caller's thread, so an unregistered request raises there and
        # responses are handed out in the order the requests were made.
        def do_request_async(method, uri, query, body, header)
          request = create_request(method, uri, query, body, header)
          signature = build_request_signature(request)
          stubbed = HTTPClientAdapter.answer(signature)
          return replay_async(request, signature, stubbed) if stubbed

          webmock_lock.synchronize { (@webmock_pending ||= []) << signature }
          super
        end

        private

        def webmock_lock = HTTPClientAdapter.lock

        # The thread builds its request again; everything but the Date header is the same.
        def take_pending(request)
          wanted = build_request_signature(request)
          webmock_lock.synchronize do
            index = @webmock_pending&.index do |signature|
              signature.method == wanted.method && signature.uri == wanted.uri && signature.body == wanted.body
            end
            @webmock_pending.delete_at(index) if index
          end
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
          @request_filter.each { |filter| filter.filter_request(request) }
          uri = Util::URI.heuristic_parse(request.header.request_uri.to_s)
          uri.query = query_string(request.header.request_query) || uri.query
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

      @lock = Mutex.new

      class << self
        attr_reader :lock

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
          response([real.status, real.reason], group(real.header), received || content_of(real))
        end

        def group(header) = header.all.group_by(&:first).transform_values { |fields| fields.map(&:last) }

        private

        def install(client, json_client)
          replace_constant(Object, :HTTPClient, const_get(client))
          replace_constant(Object, :JSONClient, const_get(json_client)) if const_defined?(:OriginalJsonClient)
        end

        # An async response is a pipe; reading it here would leave nothing for the caller.
        def content_of(real)
          content = real.content
          return content unless content.respond_to?(:read)

          content.read.tap do |text|
            body = ::HTTP::Message::Body.new
            body.init_response(StringIO.new(text))
            real.http_body = body
          end
        end
      end
    end
  end
end
