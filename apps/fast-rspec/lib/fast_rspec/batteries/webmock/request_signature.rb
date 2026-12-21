# frozen_string_literal: true

module WebMock
  # One request as a client made it.
  class RequestSignature
    attr_accessor :uri, :body
    attr_reader :method, :headers

    def initialize(method, uri, options = {})
      self.method = method
      @uri = parsed_uri?(uri) ? uri : Util::URI.normalize_uri(uri)
      @body = options[:body]
      @headers = nil
      self.headers = options[:headers] if options.key?(:headers)
    end

    def method=(method)
      @method = method.to_sym.downcase
    end

    def headers=(headers)
      @headers = Util::Headers.normalize_headers(headers)
    end

    def to_s
      "#{method.to_s.upcase} #{Util::URI.strip_default_port_from_uri_string(uri.to_s)}" \
        "#{" with body '#{body}'" unless body.to_s == ''}" \
        "#{" with headers #{Util::Headers.sorted_headers_string(headers)}" unless headers.nil? || headers.empty?}"
    end

    def hash = to_s.hash

    def eql?(other) = to_s == other.to_s
    alias == eql?

    # A request can carry Content-Type more than once; the first one counts.
    def content_type = Array(headers&.fetch('Content-Type', nil)).first

    def url_encoded? = Util::ContentType.url_encoded?(content_type)

    def json_headers? = Util::ContentType.body_format(content_type) == :json

    private

    # Ours or Addressable's; the stdlib's still needs normalizing.
    def parsed_uri?(uri)
      uri.is_a?(Util::URI) || uri.class.name == 'Addressable::URI' # rubocop:disable Style/ClassEqualityComparison -- naming it loads the gem
    end
  end
end
