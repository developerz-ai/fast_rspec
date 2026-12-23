# frozen_string_literal: true

require_relative 'net_http_request'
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

        # Whether something wants to see the whole response, which then cannot be streamed.
        def recorded? = CallbackRegistry.any_callbacks?(lib)

        def net_http_response(webmock_response, uri)
          code = webmock_response.status[0].to_s
          response = ::Net::HTTPResponse.send(:response_class, code).new('1.0', code, webmock_response.status[1])
          webmock_response.headers&.each do |name, values|
            Array(values).each { |value| response.add_field(name, value) }
          end
          response.uri = uri
          response
        end

        # Has the response read its body from `pieces`, in the block if there is one.
        def deliver_body(response, pieces)
          response.extend(::Net::WebMockHTTPResponse)
          unread = true
          response.reading_body(NetHTTPBody.new(response, pieces), true) do
            next unless block_given?

            yield response
            unread = !response.read?
          end
          response.webmock_body_unread = unread
          response
        end

        # Net::HTTP reads none for these. A stub may declare one all the same.
        def assign_body(response, body)
          response.extend(::Net::WebMockHTTPResponse)
          response.body = response.code == '204' ? nil : body
          yield response if block_given?
          response
        end

        private

        def swap(enabled, wanted)
          @enabled = enabled
          share_constants(@stand_in, OriginalNetHTTP)
          share_constants(OriginalNetHTTP, @stand_in)
          verbose = $VERBOSE
          $VERBOSE = nil # HTTPSession, an alias older Rubies have, is deprecated
          replace_constant(::Net, :HTTP, wanted) # first: it names the class
          replace_constant(::Net, :HTTPSession, wanted) if ::Net.const_defined?(:HTTPSession, false)
        ensure
          $VERBOSE = verbose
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

          deliver(request, signature, block) { |reader| super(request, nil, &reader) }
        ensure
          NetHTTPMultipartForm.release(request)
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

        def respond(stubbed, signature, request, &)
          @socket&.close # left open by an earlier, real request
          @socket = StubSocket.new
          NetHttpAdapter.stubbed(signature, stubbed)
          raise ::Net::OpenTimeout, 'execution expired' if stubbed.should_timeout

          stubbed.raise_error_if_any
          response = NetHttpAdapter.net_http_response(stubbed, request.uri)
          # A list for a body stays one, although no server could send it.
          if stubbed.body.is_a?(Array) || !response.class.body_permitted?
            return NetHttpAdapter.assign_body(response, stubbed.body, &)
          end

          response.decode_content = request.decode_content && request.response_body_permitted?
          response.body_encoding = response_body_encoding if respond_to?(:response_body_encoding)
          NetHttpAdapter.deliver_body(response, stubbed.pieces, &)
        end

        def deliver(request, signature, block, &)
          unless started?
            request['connection'] ||= 'close' # as Net::HTTP does for a connection used only once
            return connected { deliver(request, signature, block, &) }
          end

          connect_for_real
          return yield(block) if block && !NetHttpAdapter.recorded?

          response = yield
          NetHttpAdapter.performed(signature) { NetHttpAdapter.response_from(response) }
          return NetHttpAdapter.assign_body(response, response.body) unless block

          again(response, &block)
        end

        # The body has been read for the callbacks; the block gets the response as if it had not.
        def again(response, &)
          body = response.body
          return NetHttpAdapter.assign_body(response, body, &) if body.nil?

          response.instance_variable_set(:@read, false)
          NetHttpAdapter.deliver_body(response, [body], &)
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
