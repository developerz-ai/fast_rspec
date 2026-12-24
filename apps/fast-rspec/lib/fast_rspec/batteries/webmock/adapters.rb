# frozen_string_literal: true

module WebMock
  # One per HTTP client. Also the public extension point: clients such as HTTPX ship their own
  # adapter built on `adapter_for`.
  class HttpLibAdapter
    class << self
      attr_reader :lib

      def adapter_for(lib)
        @lib = lib
        HttpLibAdapterRegistry.instance.register(lib, self)
      end

      # Records the request and returns the stubbed response for it, or nil when it may go out.
      def answer(signature)
        RequestRegistry.instance.put(signature)
        response = StubRegistry.instance.response_for_request(signature)
        return response if response || WebMock.net_connect_allowed_for_request?(signature)

        # webmock-twirp has a `new` of its own there, which `raise` with two arguments does not call.
        raise NetConnectNotAllowedError.new(signature) # rubocop:disable Style/RaiseArgs
      end

      def stubbed(signature, response)
        CallbackRegistry.invoke_callbacks({ lib: }, signature, response)
        response.withhold_chunks unless response.chunks_permitted?(signature.method)
      end

      # The block translates the client's response, which is only worth it when somebody listens.
      def performed(signature)
        return unless CallbackRegistry.any_callbacks?

        CallbackRegistry.invoke_callbacks({ lib:, real_request: true }, signature, yield)
      end

      private

      def replace_constant(owner, name, value)
        owner.send(:remove_const, name)
        owner.const_set(name, value)
      end

      # Libraries define constants inside whichever class the client is at the time, and Marshal
      # looks for one in that class only, not in what it inherits from.
      def share_constants(from, to)
        (from.constants(false) - to.constants(false)).each { |name| to.const_set(name, from.const_get(name)) }
      end

      def response(status, headers, body)
        Response.new.tap do |response|
          response.status = status
          response.headers = headers
          response.body = body
        end
      end
    end
  end

  class HttpLibAdapterRegistry
    include Singleton

    attr_accessor :http_lib_adapters

    def initialize
      @http_lib_adapters = {}
    end

    def register(lib, adapter)
      @http_lib_adapters[lib] = adapter
    end

    def each_adapter(&) = @http_lib_adapters.each(&)
  end

  # Finds the HTTP clients in the process. Upstream requires every client installed; here a client
  # costs nothing until the application itself loads it, before or after WebMock.
  module HttpLibAdapters
    Client = Struct.new(:constant, :file, :features)

    CLIENTS = {
      net_http: Client.new('Net::HTTP', 'net_http', %w[net/http]),
      httpclient: Client.new('HTTPClient', 'httpclient', %w[httpclient]),
      http_rb: Client.new('HTTP::Client', 'http_rb', %w[http]),
      patron: Client.new('Patron::Session', 'patron', %w[patron]),
      curb: Client.new('Curl::Easy', 'curb', %w[curb curl]),
      em_http_request: Client.new('EventMachine::HttpClient', 'em_http_request', %w[em-http em-http-request]),
      typhoeus: Client.new('Typhoeus::Request', 'typhoeus', %w[typhoeus]),
      excon: Client.new('Excon::Connection', 'excon', %w[excon]),
      manticore: Client.new('Manticore::Client', 'manticore', %w[manticore]),
      async_http_client: Client.new('Async::HTTP::Client', 'async_http',
                                    %w[async/http async/http/client async/http/internet])
    }.freeze
    BY_FEATURE = CLIENTS.flat_map { |lib, client| client.features.map { |feature| [feature, lib] } }.to_h.freeze

    @enabled = false
    @except = []
    @lock = Monitor.new

    class << self
      # Every adapter ends up in the wanted state, except those named, which get the opposite.
      def switch(enabled, except)
        @lock.synchronize do
          @enabled = enabled
          @except = Array(except).compact
          load_available
          HttpLibAdapterRegistry.instance.each_adapter { |lib, adapter| apply(lib, adapter) }
        end
      end

      def load_available = CLIENTS.each_key { |lib| load(lib) if loaded_client?(lib) }

      def client_feature?(path) = BY_FEATURE.key?(path.to_s.delete_suffix('.rb'))

      # Called whenever a file that defines a client has been required. A new adapter starts
      # disabled, so it only needs switching when it is wanted on.
      def client_required(path)
        lib = BY_FEATURE.fetch(path.to_s.delete_suffix('.rb'))
        return if @installed&.key?(lib) || !loaded_client?(lib)

        @lock.synchronize do
          load(lib)
          apply(lib, HttpLibAdapterRegistry.instance.http_lib_adapters[lib]) if wanted_on?(lib)
        end
      end

      private

      # Applications have an HTTP::Client of their own, some with a version. Only the gem's has this.
      def loaded_client?(lib)
        return false unless Object.const_defined?(CLIENTS.fetch(lib).constant)

        lib != :http_rb || ::HTTP.const_defined?(:Chainable, false)
      end

      def load(lib)
        @installed ||= {}
        return if @installed.key?(lib)

        @installed[lib] = true
        require_relative "adapters/#{CLIENTS.fetch(lib).file}"
      end

      def wanted_on?(lib) = @enabled ^ @except.include?(lib)

      # Through the opposite state first: switching twice must not nest one patch in another.
      def apply(lib, adapter)
        if wanted_on?(lib)
          adapter.disable!
          adapter.enable!
        else
          adapter.enable!
          adapter.disable!
        end
      end
    end
  end
end

# TruffleRuby loads RubyGems in full only when first needed, and it would then redefine
# Kernel#require over the hook below.
require 'rubygems'

module Kernel # rubocop:disable Style/OneClassPerFile -- the hook belongs with what it calls
  # Aliased rather than prepended: Zeitwerk and Bootsnap alias Kernel#require too, and an alias of
  # a prepended method calls itself forever.
  alias webmock_original_require require
  private :webmock_original_require

  def require(path)
    loaded = webmock_original_require(path)
    WebMock::HttpLibAdapters.client_required(path) if loaded && WebMock::HttpLibAdapters.client_feature?(path)
    loaded
  end
  private :require

  class << self
    alias webmock_original_require require

    # Bundler.require goes through here.
    def require(path)
      loaded = webmock_original_require(path)
      WebMock::HttpLibAdapters.client_required(path) if loaded && WebMock::HttpLibAdapters.client_feature?(path)
      loaded
    end
  end
end

WebMock::HttpLibAdapters.load_available
