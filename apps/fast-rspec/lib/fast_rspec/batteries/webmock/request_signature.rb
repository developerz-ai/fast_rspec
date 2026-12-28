# frozen_string_literal: true

module WebMock
  # One request as a client made it.
  class RequestSignature
    LONG = 1000

    attr_accessor :uri

    # Whether the client made up the multipart boundary in the Content-Type, so that no stub can name it.
    attr_accessor :boundary_generated
    attr_reader :method, :headers, :body

    # `serialized_body:` is what goes over the wire when `body` is a file or a stream, which a
    # `with` block still gets as it is.
    def initialize(method, uri, options = {})
      self.method = method
      @uri = parsed_uri?(uri) ? uri : Util::URI.normalize_uri(uri)
      @body = options[:body]
      @serialized_body = options[:serialized_body]
      @headers = nil
      self.headers = options[:headers] if options.key?(:headers)
    end

    # Nothing changeable is shared, so what is kept of a request stays as the request was. A body
    # that is no string is shared, for a `with` block that knows it by identity, beside a copy.
    def initialize_copy(source)
      super
      @uri = @uri.dup
      @serialized_body = own(@serialized_body || (@body unless @body.is_a?(String)))
      @body = own(@body) if @body.is_a?(String)
      @headers = own(@headers)
    end

    # For the list of requests: a copy with the body as it was sent. What a stream has is unknown.
    def recorded
      body = serialized_body
      body = body.respond_to?(:read) && !body.is_a?(Pathname) ? body.to_s : own(body)
      dup.tap { |copy| copy.body = body }
    end

    # Whether the body the client was given and what is recorded of it are not the same.
    def serialized? = !@serialized_body.nil?

    def method=(method)
      @method = method.to_sym.downcase
    end

    def headers=(headers)
      @headers = Util::Headers.normalize_headers(headers)
    end

    def body=(body)
      @body = body
      @serialized_body = nil
    end

    def serialized_body = @serialized_body || body

    def headers_without_boundary = headers.merge('Content-Type' => content_type[/\A[^;]*/])

    def to_s
      body = readable_body
      "#{method.to_s.upcase} #{Util::URI.strip_default_port_from_uri_string(uri.to_s)}" \
        "#{" with body '#{body}'" unless body.empty?}" \
        "#{" with headers #{Util::Headers.sorted_headers_string(headers)}" unless headers.nil? || headers.empty?}"
    end

    def hash = identity.hash

    def eql?(other) = other.is_a?(RequestSignature) && identity == other.identity
    alias == eql?

    # A request can carry Content-Type more than once; the first one counts.
    def content_type = Array(headers&.fetch('Content-Type', nil)).first

    def url_encoded? = Util::ContentType.url_encoded?(content_type)

    def json_headers? = Util::ContentType.body_format(content_type) == :json

    protected

    # No headers and none declared are the same request.
    def identity
      body = serialized_body
      headers = self.headers
      headers = nil if headers && headers.empty?
      # Two streams of the same bytes are different ones to a `with` block.
      [method, uri_without_default_port, body.is_a?(String) ? body.b : body, headers,
       boundary_generated ? true : false, serialized? ? @body.object_id : nil]
    end

    private

    # Asked for several times per request; ours remembers it.
    def uri_without_default_port
      uri.is_a?(Util::URI) ? uri.normalized_string : Util::URI.strip_default_port_from_uri_string(uri.to_s)
    end

    # Uploaded files would fill the screen.
    def readable_body
      body = serialized_body
      return "multipart body (#{body.bytesize} bytes)" if boundary_generated && body.to_s.bytesize > LONG

      Util::Text.utf8(body)
    end

    def own(value)
      case value
      when String, Struct then value.dup
      when File then Pathname.new(value.path)
      when Array then value.map { |element| own(element) }
      when Hash then value.transform_values { |element| own(element) }
      else value
      end
    end

    # Ours or Addressable's; the stdlib's still needs normalizing.
    def parsed_uri?(uri)
      uri.is_a?(Util::URI) || uri.class.name == 'Addressable::URI' # rubocop:disable Style/ClassEqualityComparison -- naming it loads the gem
    end
  end
end
