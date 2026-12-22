# frozen_string_literal: true

module WebMock
  # What Net::HTTP will send for a request.
  module NetHTTPUtility
    module_function

    def get_uri(net_http, path = nil)
      host = net_http.address
      host = "[#{host}]" if host.include?(':') && !host.start_with?('[')
      "#{net_http.use_ssl? ? 'https' : 'http'}://#{host}:#{net_http.port}#{path}"
    end

    # Also settles the request's body, as sending it would: an argument, a stream, a form or its own.
    def request_signature_from_request(net_http, request, body = nil)
      form = NetHTTPMultipartForm.prepare(request)
      request.set_body_internal(sent_body(request, body))
      body = request.body || (form ? form.body : url_encoded_form(request))
      signature = RequestSignature.new(request.method, get_uri(net_http, request_path(request)),
                                       body:, headers: request.to_hash)
      signature.boundary_generated = !form.nil?
      signature
    end

    # A stream set on the request is read whatever it says it can do.
    def sent_body(request, body)
      stream = request.body_stream
      return body.respond_to?(:read) ? Util::UploadBody.read(body) : body unless stream

      Util::UploadBody.read(stream).tap { request.body_stream = nil }
    end

    # Requests through a proxy, and those built from a URI object, carry more than the path.
    def request_path(request)
      path = request.path
      path = path.request_uri if path.respond_to?(:request_uri)
      return '/*' if path == '*' # OPTIONS for the server as a whole

      path.start_with?('http') ? Util::URI.heuristic_parse(path).request_uri : path
    end

    # Encoded each time it is sent, so the request keeps the form. An enumerator may be read only
    # once, and that is for Net::HTTP to do.
    def url_encoded_form(request)
      form = request.instance_variable_get(:@body_data)
      return unless form.is_a?(Hash) || form.is_a?(Array)

      request.content_type = 'application/x-www-form-urlencoded'
      ::URI.encode_www_form(form)
    end
  end

  # A request built with `set_form(parts, 'multipart/form-data')`. Net::HTTP encodes the form while
  # it sends it, with a new boundary each time.
  class NetHTTPMultipartForm
    TYPE = %r{\Amultipart/form-data\z}i

    class << self
      # Settles the boundary, so what is recorded is what gets sent.
      def prepare(request)
        form = request.instance_variable_get(:@body_data)
        return unless form && TYPE.match?(request.content_type)

        request.instance_variable_set(:@webmock_form, new(request, form))
      end

      # The next time it is sent, the request gets another boundary.
      def release(request)
        request.instance_variable_get(:@webmock_form)&.release
        request.instance_variable_set(:@webmock_form, nil)
      end
    end

    def initialize(request, form)
      @request = request
      @form = form
      @declared = request.instance_variable_get(:@form_option) || {}
      @content_type = request['content-type']
      @options = { **@declared, boundary: @declared[:boundary] || SecureRandom.urlsafe_base64(40) }
      request.instance_variable_set(:@form_option, @options)
      request.set_content_type(request.content_type, boundary: @options[:boundary])
    end

    def release
      @request.instance_variable_set(:@form_option, @declared)
      @request['content-type'] = @content_type
    end

    # As Net::HTTP encodes it; nil when that takes reading something that cannot be put back.
    def body
      return unless @form.is_a?(Hash) || @form.is_a?(Array)
      return if @form.any? { |_, value| value.respond_to?(:read) && !Util::UploadBody.rewindable?(value) }

      read = {}.compare_by_identity
      parts = @form.map { |name, value, settings = {}| [name, *part(value, settings, read)] }
      encoded = StringIO.new(+''.b)
      ::Net::HTTP::Post.new('/').send(:encode_multipart_form_data, encoded, parts, @options)
      encoded.string
    end

    private

    # A copy of what is left in a file. A second field with the same one gets nothing.
    def part(value, settings, read)
      return [value, settings] unless value.respond_to?(:read)

      settings = { filename: File.basename(value.to_path) }.merge(settings) if value.respond_to?(:to_path)
      content = read.key?(value) ? '' : Util::UploadBody.peek(value)
      read[value] = true
      [StringIO.new(content), settings]
    end
  end
end
