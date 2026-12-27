# frozen_string_literal: true

module WebMock
  # `to_rack(app)`: the app answers, given the environment a server would build for the request.
  class RackResponse < Response
    def initialize(app) # rubocop:disable Lint/MissingSuper -- it has no parts until evaluated
      require 'rack' # the app may be a lambda, and nothing else have loaded it
      @app = app
    end

    def evaluate(request)
      status, headers, body = @app.call(build_rack_env(request))
      Response.new(status: [status, Rack::Utils::HTTP_STATUS_CODES[status]], headers:, body: read(body))
    end

    def build_rack_env(request)
      uri = request.uri
      body = (request.body || '').b
      headers = request.headers || {}
      env = uri_env(uri).merge(
        'REQUEST_METHOD' => request.method.to_s.upcase, 'SERVER_PROTOCOL' => 'HTTP/1.1', 'SCRIPT_NAME' => '',
        'CONTENT_LENGTH' => body.bytesize.to_s, 'rack.input' => StringIO.new(body), 'rack.errors' => $stderr,
        'rack.url_scheme' => uri.scheme, 'rack.run_once' => true
      )
      env.merge!(rack2_env) unless rack3?
      env.merge!(header_env(headers))
    end

    private

    def read(body)
      text = +''
      body.each { |chunk| text << chunk }
      body.close if body.respond_to?(:close)
      text
    end

    # Many clients add Host only while sending, so it is filled in here as they would.
    def uri_env(uri)
      port = uri.inferred_port
      env = { 'PATH_INFO' => uri.path, 'QUERY_STRING' => uri.query || '', 'SERVER_NAME' => uri.host,
              'SERVER_PORT' => port.to_s,
              'HTTP_HOST' => port == uri.default_port ? uri.host : "#{uri.host}:#{port}" }
      env['HTTP_AUTHORIZATION'] = Util::Headers.basic_auth_header(uri.userinfo) if uri.userinfo
      env
    end

    def rack3? = Rack.const_defined?(:RELEASE) && Rack::RELEASE.to_i >= 3

    def rack2_env = { 'rack.version' => Rack::VERSION, 'rack.multithread' => false, 'rack.multiprocess' => false }

    # The body is complete and decoded, so the headers describing its transfer do not apply.
    def header_env(headers)
      headers.except('Content-Length', 'Transfer-Encoding').to_h do |name, value|
        key = name == 'Content-Type' ? 'CONTENT_TYPE' : "HTTP_#{name.tr('-', '_').upcase}"
        [key, Array(value).map { |one| one.to_s.b }.join(name == 'Cookie' ? '; ' : Util::Headers::JOIN)]
      end
    end
  end
end
