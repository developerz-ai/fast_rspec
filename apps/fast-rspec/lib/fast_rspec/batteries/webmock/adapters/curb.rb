# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class CurbAdapter < HttpLibAdapter
      OriginalCurlEasy = ::Curl::Easy

      adapter_for :curb

      class << self
        def enable! = replace_constant(::Curl, :Easy, ::Curl::WebMockCurlEasy)

        def disable! = replace_constant(::Curl, :Easy, OriginalCurlEasy)

        # The reason phrase and headers of the last response in curl's output.
        def parse_header_string(text)
          status, *lines = text.split("\r\n\r\n").last.to_s.split("\r\n")
          reason = status.to_s[%r{\AHTTP/\d+(?:\.\d+)? \d{3}\s*(.*)}, 1]
          return [nil, {}] unless reason

          headers = lines.each_with_object({}) do |line, found|
            name, value = line.split(':', 2)
            (found[name] ||= []) << value.to_s.strip if name
          end
          [reason, headers.transform_values { |all| all.size == 1 ? all.first : all }]
        end

        def build_webmock_response(easy)
          reason, headers = parse_header_string(easy.header_str)
          response([easy.response_code, reason], headers, easy.body_str)
        end
      end
    end
  end
end

module Curl # rubocop:disable Style/OneClassPerFile -- upstream's name for it
  # libcurl keeps the request in C, where it cannot be read back, so this notes the method, body and
  # callbacks as they are set. A stubbed response is held here and shadows the native accessors.
  class WebMockCurlEasy < WebMock::HttpLibAdapters::CurbAdapter::OriginalCurlEasy
    ADAPTER = WebMock::HttpLibAdapters::CurbAdapter
    private_constant :ADAPTER

    CALLBACKS = %i[success failure missing header body complete progress debug].freeze

    CALLBACKS.each do |name|
      define_method(:"on_#{name}") do |&block|
        webmock_callbacks[name] = block
        super(&block)
      end
    end

    def http(method)
      @webmock_method = method.is_a?(Hash) ? method['method'] : method
      super
    end

    %i[get head delete].each do |verb|
      define_method(:"http_#{verb}") do
        @webmock_method = verb
        super()
      end
    end

    # In curb since 1.0.8.
    if method_defined?(:http_patch)
      def http_patch(*data)
        @webmock_method = :patch
        @webmock_body = data.join('&') unless data.empty?
        super
      end
    end

    def http_post(*data)
      @webmock_method = :post
      @webmock_body = data.join('&') unless data.empty?
      super
    end
    alias post http_post

    def http_put(data = nil)
      @webmock_method = :put
      @webmock_put_data = data if data
      super
    end
    alias put http_put

    def put_data=(data)
      @webmock_method = :put
      @webmock_put_data = data
      super
    end

    def post_body=(data)
      @webmock_method = :post
      super
    end

    def delete=(value)
      @webmock_method = :delete if value
      super
    end

    def head=(value)
      @webmock_method = :head if value
      super
    end

    def perform
      @webmock_method ||= :get
      webmock_exchange { super }
    ensure
      # A body given to http_post or http_patch is for that request only.
      @webmock_method = @webmock_body = nil
    end

    def reset
      @webmock_response = nil
      super
    end

    def body_str = webmock_part(:body) { super }
    alias body body_str

    def response_code = webmock_part(:code) { super }
    alias code response_code

    def header_str = webmock_part(:header) { super }
    alias head header_str

    def last_effective_url = webmock_part(:effective_url) { super }

    def content_type = webmock_part(:content_type) { super }

    # An array body with chunked encoding stands for the chunks.
    def chunked_response? = webmock_part(:chunked) { false }

    private

    def webmock_callbacks = @webmock_callbacks ||= {}

    def webmock_part(name)
      @webmock_response ? @webmock_response[name] : yield
    end

    def webmock_exchange
      signature = webmock_signature
      webmock_debug_request(signature)
      stubbed = ADAPTER.answer(signature)
      return webmock_replay(signature, stubbed) if stubbed

      @webmock_response = nil
      result = yield
      ADAPTER.performed(signature) { ADAPTER.build_webmock_response(self) }
      result
    end

    def webmock_replay(signature, stubbed)
      raise ::Curl::Err::TimeoutError if stubbed.should_timeout

      stubbed.raise_error_if_any
      @webmock_response = webmock_parts(stubbed)
      webmock_debug_response(stubbed)
      ADAPTER.stubbed(signature, stubbed)
      location = stubbed.headers&.fetch('Location', nil)
      return webmock_follow(location) if location && follow_location?

      webmock_run_callbacks
      true
    end

    def webmock_parts(stubbed)
      headers = stubbed.headers || {}
      lines = headers.map { |name, value| "#{name}: #{Array(value).join(', ')}" }
      { body: stubbed.body, code: stubbed.status[0], content_type: headers['Content-Type'], effective_url: url,
        chunked: headers['Transfer-Encoding'] == 'chunked' && stubbed.body.is_a?(Array),
        header: "HTTP/1.1 #{stubbed.status[0]} #{stubbed.status[1]}\r\n#{lines.join("\r\n")}" }
    end

    # The caller's url stays what it was, as it does with libcurl.
    def webmock_follow(location)
      original_url = url
      self.url = location
      webmock_exchange { http(@webmock_method) }
    ensure
      self.url = original_url
    end

    def webmock_run_callbacks
      call = ->(name, *args) { webmock_callbacks[name]&.call(*args) }
      call[:progress, 0.0, 1.0, 0.0, 1.0]
      header_str.lines.each { |line| call[:header, line] }
      (chunked_response? ? body_str : [body_str]).each { |chunk| call[:body, chunk] }
      call[:complete, self]
      case response_code
      when 200..299 then call[:success, self]
      when 400..499 then call[:missing, self, response_code]
      when 500..599 then call[:failure, self, response_code]
      end
    end

    def webmock_signature
      body = case @webmock_method.to_s.downcase
             when 'post', 'patch' then @webmock_body || post_body
             when 'put' then @webmock_put_data
             end
      WebMock::RequestSignature.new(@webmock_method, url, body:, headers: webmock_headers)
    end

    def webmock_headers
      named = headers.is_a?(Array) ? headers.to_h { |header| header.split(':', 2).map(&:strip) } : headers
      return named unless username

      named.merge('Authorization' => WebMock::Util::Headers.basic_auth_header(username, password))
    end

    # What libcurl reports while it works, with its message types: 0 text, 1 header in, 2 header
    # out, 4 data out.
    def webmock_debug_request(signature)
      debug = webmock_callbacks[:debug] || return
      uri = signature.uri
      debug.call("Trying 127.0.0.1...\r\n", 0)
      debug.call("Connected to #{uri.hostname}\r\n", 0)
      lines = ["#{signature.method.to_s.upcase} #{uri.path} HTTP/1.1", "Host: #{uri.hostname}",
               *webmock_headers.map { |name, value| "#{name}: #{value}" }]
      debug.call("#{lines.join("\r\n")}\r\n\r\n", 2)
      return unless signature.body

      size = signature.body.bytesize
      debug.call("#{signature.body}\r\n", 4)
      debug.call("upload completely sent off: #{size} out of #{size} bytes\r\n", 0)
    end

    def webmock_debug_response(stubbed)
      debug = webmock_callbacks[:debug] || return
      header_str.each_line(chomp: true) { |line| debug.call("#{line}\r\n", 1) }
      debug.call("\r\n", 1) if stubbed.headers
    end
  end
end
