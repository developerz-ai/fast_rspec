# frozen_string_literal: true

require_relative 'net_http_response'

# Stands in for the connection until a request really goes out.
class StubSocket
  attr_accessor :read_timeout, :continue_timeout, :write_timeout

  def initialize(*)
    @closed = false
  end

  def closed? = @closed

  def close
    @closed = true
    nil
  end

  def readuntil(*); end

  def io = @io ||= StubIO.new

  class StubIO
    def setsockopt(*); end
    def peer_cert; end
    def peeraddr = ['AF_INET', 443, '127.0.0.1', '127.0.0.1']
    def ssl_version = 'TLSv1.3'
    def cipher = ['TLS_AES_128_GCM_SHA256', 'TLSv1.3', 128, 128]
  end
end

module WebMock # rubocop:disable Style/OneClassPerFile -- StubSocket is upstream's global
  module NetHTTPUtility
    module_function

    def get_uri(net_http, path = nil)
      host = net_http.address
      host = "[#{host}]" if host.include?(':') && !host.start_with?('[')
      "#{net_http.use_ssl? ? 'https' : 'http'}://#{host}:#{net_http.port}#{path}"
    end

    # Also settles the request's body, as sending it would: an argument, a stream or its own.
    def request_signature_from_request(net_http, request, body = nil)
      if request.body_stream
        body = request.body_stream.read
        request.body_stream = nil
      end
      request.set_body_internal(body.respond_to?(:read) ? body.read : body)
      RequestSignature.new(request.method, get_uri(net_http, request_path(request)),
                           body: request.body, headers: request.to_hash)
    end

    # Requests through a proxy, and those built from a URI object, carry more than the path.
    def request_path(request)
      path = request.path
      path = path.request_uri if path.respond_to?(:request_uri)
      path.start_with?('http') ? Util::URI.heuristic_parse(path).request_uri : path
    end
  end

  module HttpLibAdapters
    class NetHttpAdapter < HttpLibAdapter
      OriginalNetHTTP = ::Net::HTTP

      adapter_for :net_http

      class << self
        # Connections opened while WebMock was on outlive it, so they ask on every request.
        def enabled? = @enabled

        def enable! = swap(true, @stand_in)

        def disable! = swap(false, OriginalNetHTTP)

        def response_from(net_http_response)
          response([net_http_response.code.to_i, net_http_response.message], net_http_response.to_hash,
                   net_http_response.body)
        end

        def net_http_response(webmock_response, uri)
          code = webmock_response.status[0].to_s
          response = ::Net::HTTPResponse.send(:response_class, code).new('1.0', code, webmock_response.status[1])
          webmock_response.headers&.each do |name, values|
            Array(values).each { |value| response.add_field(name, value) }
          end
          response.instance_variable_set(:@body, code == '204' ? nil : webmock_response.body)
          response.instance_variable_set(:@read, true)
          response.uri = uri
          response.extend(::Net::WebMockHTTPResponse)
        end

        private

        def swap(enabled, wanted)
          @enabled = enabled
          share_constants(@stand_in, OriginalNetHTTP)
          share_constants(OriginalNetHTTP, @stand_in)
          verbose = $VERBOSE
          $VERBOSE = nil # HTTPSession, an alias older Rubies have, is deprecated
          replace_constant(::Net, :HTTPSession, wanted) if ::Net.const_defined?(:HTTPSession, false)
          replace_constant(::Net, :HTTP, wanted)
        ensure
          $VERBOSE = verbose
        end

        # Libraries define constants inside whichever class is Net::HTTP at the time.
        def share_constants(from, to)
          (from.constants(false) - to.constants(false)).each { |name| to.const_set(name, from.const_get(name)) }
        end
      end

      # Net::HTTP itself, with requests answered from the stubs. A connection is only opened when
      # a request is allowed out.
      module Interception
        def request(request, body = nil, &block)
          unless NetHttpAdapter.enabled?
            connect_for_real if started?
            return super
          end

          signature = NetHTTPUtility.request_signature_from_request(self, request, body)
          stubbed = NetHttpAdapter.answer(signature)
          return respond(stubbed, signature, request, &block) if stubbed

          deliver(request, signature, block) { super(request, nil, &nil) }
        end

        private

        # `start` and the connection of an unstarted `request` both end up here.
        def do_start(connect: !NetHttpAdapter.enabled? || connect_on_start?)
          return super() if connect

          @socket = StubSocket.new
          @started = true
        end

        def connect_on_start?
          setting = Config.instance.net_http_connect_on_start
          setting ? WebMock.net_http_connect_on_start?(Util::URI.parse(NetHTTPUtility.get_uri(self))) : false
        end

        # The closed stub stays in place while connecting, so a failed attempt is made again.
        def connect_for_real
          return unless @socket.is_a?(StubSocket)

          @socket.close
          do_start(connect: true)
        end

        def respond(stubbed, signature, request)
          @socket&.close # left open by an earlier, real request
          @socket = StubSocket.new
          NetHttpAdapter.stubbed(signature, stubbed)
          raise ::Net::OpenTimeout, 'execution expired' if stubbed.should_timeout

          stubbed.raise_error_if_any
          response = NetHttpAdapter.net_http_response(stubbed, request.uri)
          yield response if block_given?
          response
        end

        def deliver(request, signature, block, &)
          unless started?
            request['connection'] ||= 'close' # as Net::HTTP does for a connection used only once
            return connected { deliver(request, signature, block, &) }
          end

          connect_for_real
          response = yield
          NetHttpAdapter.performed(signature) { NetHttpAdapter.response_from(response) }
          response.extend(::Net::WebMockHTTPResponse)
          block&.call(response)
          response
        end

        def connected
          do_start(connect: true)
          yield
        ensure
          do_finish if started?
        end
      end

      # Unnamed, so it takes the name Net::HTTP when it takes the place.
      @stand_in = Class.new(OriginalNetHTTP) { include Interception }
    end
  end
end
