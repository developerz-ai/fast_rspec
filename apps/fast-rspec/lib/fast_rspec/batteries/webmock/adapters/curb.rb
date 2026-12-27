# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class CurbAdapter < HttpLibAdapter
      OriginalCurlEasy = ::Curl::Easy
      OriginalCurlMulti = ::Curl::Multi
      # Older ones keep their list of handles in C, out of reach.
      MULTI = OriginalCurlMulti.method_defined?(:_add) && OriginalCurlMulti.method_defined?(:requests)

      # What is kept of a multipart field, whose content may change later.
      Field = Struct.new(:name, :content, :content_type, :local_file, :remote_file) do
        def self.of(field) = new(*members.map { |member| field.public_send(member) }).dup

        def initialize_copy(source)
          super
          each_pair { |member, value| self[member] = value.dup if value.is_a?(String) }
        end

        def to_s = "#{name}=#{::URI.encode_uri_component(content.to_s)}"
      end

      adapter_for :curb

      class << self
        def enable!
          replace_constant(::Curl, :Easy, ::Curl::WebMockCurlEasy)
          replace_constant(::Curl, :Multi, ::Curl::WebMockCurlMulti) if MULTI
        end

        def disable!
          replace_constant(::Curl, :Easy, OriginalCurlEasy)
          replace_constant(::Curl, :Multi, OriginalCurlMulti) if MULTI
        end

        # The reason phrase, headers and trailers of the last response in curl's output.
        def parse_header_string(text)
          status, *lines = text[%r{.*^(HTTP/.*)}m, 1].to_s.split(/(?:\r\n)+/)
          reason = status.to_s[%r{\AHTTP/\d+(?:\.\d+)? \d{3}\s*(.*)}, 1]
          return [nil, {}] unless reason

          headers = lines.each_with_object({}) do |line, found|
            name, value = line.split(':', 2)
            (found[name] ||= []) << value.to_s.strip if name
          end
          [reason, headers.transform_values { |all| all.size == 1 ? all.first : all }]
        end

        # `received` is what went to the caller's blocks, which libcurl then does not keep.
        def build_webmock_response(easy, received)
          reason, headers = parse_header_string(received[:header] || easy.header_str.to_s)
          response([easy.response_code, reason], headers, received[:body] || easy.body_str)
        end

        # Fields are copied; of anything else the list of requests keeps the text.
        def recorded_fields(body)
          case body
          when Array then body.map { |field| recorded_fields(field) }
          when ::Curl::PostField then Field.of(body)
          else body
          end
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

    CALLBACKS = %i[success failure missing redirect header body complete progress debug]
                .select { |name| method_defined?(:"on_#{name}") }.freeze
    MOST_REDIRECTS = 30 # libcurl's own limit
    TIMED_OUT = 28
    WRITE_FAILED = 23
    private_constant :MOST_REDIRECTS, :TIMED_OUT, :WRITE_FAILED

    CALLBACKS.each do |name|
      define_method(:"on_#{name}") do |&block|
        previous = webmock_callbacks[name]
        webmock_callbacks[name] = block
        # That one is ours for good once a multi ran this handle.
        super(&webmock_native_callback(name, block)) unless name == :complete && @webmock_completes
        previous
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
      @webmock_put_data = webmock_upload(data) if data
      super
    end
    alias put http_put

    def put_data=(data)
      @webmock_method = :put
      @webmock_put_data = webmock_upload(data)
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
      webmock_exchange { super }
    ensure
      webmock_forget_request
    end

    def reset
      webmock_leave_queue
      webmock_forget_request
      webmock_callbacks.clear
      @webmock_response = @webmock_transfer = @webmock_completes = nil
      super
    end

    def close
      webmock_leave_queue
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

    def last_result = webmock_part(:result) { super }

    # An array body with chunked encoding stands for the chunks.
    def chunked_response? = webmock_part(:chunked) { false }

    # For WebMockCurlMulti, which runs the same exchange in steps.
    module Steps
      # Whether `perform` is at work, on a multi of its own.
      def webmock_performing? = @webmock_performing ? true : false

      def webmock_signature
        headers = webmock_headers
        body = webmock_request_body
        serialized_body = WebMock::Util::UploadBody.sent(body,
                                                         headers) || (if multipart_form_post?
                                                                        ADAPTER.recorded_fields(body)
                                                                      end)
        WebMock::RequestSignature.new(@webmock_method || :get, url, body:, serialized_body:, headers:)
      end

      # Takes the stubbed response as the handle's. Gives the address it redirects to, if that is to
      # be followed.
      def webmock_take(signature, stubbed)
        @webmock_response = webmock_parts(signature, stubbed)
        return if stubbed.should_timeout

        webmock_debug_response(stubbed)
        ADAPTER.stubbed(signature, stubbed)
        location = stubbed.headers&.fetch('Location', nil)
        webmock_absolute(location) if location && follow_location?
      end

      def webmock_too_many_redirects?(followed)
        limit = max_redirects
        followed >= (limit.nil? || limit.negative? ? MOST_REDIRECTS : limit)
      end

      # A multi reports what went wrong as libcurl does, `perform` gives the status.
      def webmock_run_callbacks(result: nil, on_multi: false)
        webmock_deliver_response unless result
        @webmock_response[:result] = result if result
        result = last_result
        code = response_code
        webmock_callbacks[:complete]&.call(self)
        outcome = webmock_outcome(result, code)
        block = webmock_callbacks[outcome] || return
        return block.call(self) if outcome == :success

        block.call(self, on_multi || result.positive? ? ::Curl::Easy.error(result) : code)
      end

      # Goes to another address for as long as libcurl is at it; `url` then is the caller's again.
      def webmock_go_to(address)
        @webmock_own_url ||= url
        self.url = address
      end

      def webmock_return
        self.url = @webmock_own_url if @webmock_own_url
        @webmock_own_url = nil
      end

      # Before libcurl transfers for a multi. That ends with `on_complete`, whatever block it has then.
      def webmock_watch(signature)
        @webmock_response = nil
        @webmock_transfer = signature
        @webmock_received = {}
        return if @webmock_completes

        @webmock_completes = true
        ADAPTER::OriginalCurlEasy.instance_method(:on_complete).bind_call(self) { webmock_completed }
      end

      # A body given to a request is for that one only.
      def webmock_forget_request
        @webmock_method = @webmock_body = @webmock_put_data = nil
      end
    end
    include Steps

    private

    def webmock_callbacks = @webmock_callbacks ||= {}

    def webmock_part(name)
      @webmock_response ? @webmock_response[name] : yield
    end

    # libcurl keeps neither what `on_body` got nor what `on_header` did.
    def webmock_native_callback(name, block)
      return block unless block && %i[body header].include?(name)

      proc do |data|
        (@webmock_received[name] ||= +''.b) << data if @webmock_received && WebMock::CallbackRegistry.any_callbacks?
        block.call(data)
      end
    end

    def webmock_exchange(followed = 0, &)
      signature = webmock_signature
      webmock_debug_request(signature)
      stubbed = ADAPTER.answer(signature)
      stubbed ? webmock_replay(signature, stubbed, followed, &) : webmock_perform(signature, &)
    end

    def webmock_perform(signature)
      @webmock_response = nil
      @webmock_received = {}
      @webmock_performing = true
      result = yield
      ADAPTER.performed(signature) { ADAPTER.build_webmock_response(self, @webmock_received) }
      result
    ensure
      @webmock_performing = false
      @webmock_received = nil
    end

    def webmock_replay(signature, stubbed, followed, &native)
      raise ::Curl::Err::TimeoutError if stubbed.should_timeout

      stubbed.raise_error_if_any
      if (address = webmock_take(signature, stubbed))
        raise ::Curl::Err::TooManyRedirectsError if webmock_too_many_redirects?(followed)

        return webmock_follow(address) { webmock_exchange(followed + 1, &native) }
      end
      webmock_run_callbacks
      raise ::Curl::Err::WriteError if last_result == WRITE_FAILED && !webmock_callbacks[:failure]

      true
    end

    def webmock_follow(address)
      webmock_go_to(address)
      yield
    ensure
      webmock_return
    end

    def webmock_completed
      signature = @webmock_transfer
      received = @webmock_received
      @webmock_transfer = @webmock_received = nil
      if signature
        webmock_return
        webmock_forget_request
        ADAPTER.performed(signature) { ADAPTER.build_webmock_response(self, received) } if last_result.zero?
      end
      webmock_callbacks[:complete]&.call(self)
    end

    # A handle waiting for a stubbed response is not in libcurl's hands.
    def webmock_leave_queue
      queue = multi
      queue.remove(self) if queue.respond_to?(:webmock_queued?) && queue.webmock_queued?(self)
    end

    def webmock_parts(signature, stubbed)
      if stubbed.should_timeout # `on_body` gets the empty body, but only with a multi, as from WebMock 6.0.0
        return { body: '', pieces: [''], code: 0, header: '', effective_url: url, result: TIMED_OUT }
      end

      headers = stubbed.headers || {}
      streamed = stubbed.body_chunks && webmock_callbacks[:body]
      { body: streamed ? nil : stubbed.body, code: stubbed.status[0], content_type: headers['Content-Type'],
        effective_url: url, chunked: headers['Transfer-Encoding'] == 'chunked' && stubbed.body.is_a?(Array),
        header: webmock_head(stubbed.status, headers), result: 0,
        pieces: webmock_pieces(signature, stubbed), streamed: }
    end

    # Chunks are for a response that has a body on the wire.
    def webmock_pieces(signature, stubbed)
      silent = signature.method == :head || [204, 304].include?(stubbed.status[0])
      stubbed.body_chunks && silent ? [] : stubbed.pieces.flatten(1)
    end

    # Cookies cannot share a line.
    def webmock_head(status, headers)
      lines = headers.flat_map do |name, value|
        next Array(value).map { |cookie| "#{name}: #{cookie}" } if name == 'Set-Cookie'

        "#{name}: #{Array(value).join(', ')}"
      end
      "HTTP/1.1 #{status[0]} #{status[1]}\r\n#{lines.join("\r\n")}"
    end

    # As it is given if it is complete.
    def webmock_absolute(location)
      return location if location.match?(%r{\A[a-z][a-z\d+.-]*://}i)

      ::URI.join(url.include?('://') ? url : "http://#{url}", location).to_s
    end

    def webmock_deliver_response
      webmock_callbacks[:progress]&.call(0.0, 1.0, 0.0, 1.0)
      header_str.lines.each { |line| webmock_callbacks[:header]&.call(line) }
      block = webmock_callbacks[:body] || return
      @webmock_response[:pieces].each do |piece|
        taken = block.call(+piece) # which may change it
        next unless @webmock_response[:streamed] && taken.is_a?(Integer) && taken != piece.bytesize

        return @webmock_response[:result] = WRITE_FAILED
      end
    end

    def webmock_outcome(result, code)
      return :failure if result.positive?

      case code
      when 200..299 then :success
      when 300..399 then :redirect
      when 400..499 then :missing
      when 500..599 then :failure
      end
    end

    # Streams and fields stay what they are; anything else is sent as the text it is now.
    def webmock_upload(data)
      case data
      when nil then nil
      when String then data.dup
      when Array then multipart_form_post? ? data : data.join('&')
      else data.respond_to?(:read) || multipart_form_post? ? data : data.to_s
      end
    end

    def webmock_request_body
      case @webmock_method.to_s.downcase
      when 'post', 'patch' then @webmock_body || post_body
      when 'put' then @webmock_put_data
      end
    end

    def webmock_headers
      pairs = headers.map { |name, value| value ? [name.to_s, value] : webmock_header(name) }
      # The first one of these is the server's to believe.
      agent, others = pairs.partition { |name, _| name.casecmp?('User-Agent') }
      agent = agent.find(&:last) || ['User-Agent', useragent]
      named = [*others, agent].to_h.compact
      return named unless username

      named.merge('Authorization' => WebMock::Util::Headers.basic_auth_header(username, password))
    end

    # `Name;` is a header without a value to libcurl. It ignores a line with neither sign.
    def webmock_header(line)
      name, value = line.split(':', 2)
      return [name.strip, value.strip] if value

      [line.delete_suffix(';').strip, line.end_with?(';') ? '' : nil]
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
      body = signature.serialized_body
      return unless body

      size = body.to_s.bytesize
      debug.call("#{body}\r\n", 4)
      debug.call("upload completely sent off: #{size} out of #{size} bytes\r\n", 0)
    end

    def webmock_debug_response(stubbed)
      debug = webmock_callbacks[:debug] || return
      header_str.each_line(chomp: true) { |line| debug.call("#{line}\r\n", 1) }
      debug.call("\r\n", 1) if stubbed.headers
    end
  end
end

require_relative 'curb_multi' if WebMock::HttpLibAdapters::CurbAdapter::MULTI
