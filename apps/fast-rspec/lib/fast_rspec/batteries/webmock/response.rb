# frozen_string_literal: true

require 'pathname'
require 'stringio'

module WebMock
  class ResponseFactory
    def self.response_for(options)
      options.respond_to?(:call) ? DynamicResponse.new(options) : Response.new(options)
    end
  end

  # A declared response. Any part may be a proc, evaluated against the request that gets it.
  class Response
    class InvalidBody < StandardError; end

    BODY_TYPES = [Proc, IO, Pathname, String, Array].freeze
    OPTIONS = %w[headers status body body_chunks exception should_timeout].freeze

    # Net::HTTP reads a status line only with a minor version, which HTTP/2 and HTTP/3 do not have.
    module AnyHTTPVersion
      # `readline` comes through here, and newer versions of net-http call it themselves.
      def readuntil(*, **) = super.sub(%r{\AHTTP/(\d)(?=\s)}, 'HTTP/\1.0')
    end
    private_constant :AnyHTTPVersion

    @odd_statuses = {}
    @lock = Mutex.new

    class << self
      # Once for each: a suite declares the same one many times.
      def warn_about_status(status)
        return if @lock.synchronize { @odd_statuses.key?(status).tap { @odd_statuses[status] = true } }

        rack = ", or Rack::Utils.status_code(#{status.inspect}) in a Rack app" if status.is_a?(Symbol)
        Deprecation.warning("status #{status.inspect} is not an HTTP status code, so HTTP clients get a broken " \
                            "status from it. Use a number such as 200#{rack}. A future major version of WebMock " \
                            'will raise ArgumentError for it.')
      end
    end

    # `body_chunks` is what a streaming client is given piece by piece, nil when nothing says how
    # the body is cut.
    attr_reader :headers, :exception, :body_chunks

    # `options` is a hash, or a raw HTTP response as `curl -is` prints it.
    def initialize(options = {})
      self.options =
        case options
        when IO, StringIO then read_raw_response(options)
        when String then read_raw_response(StringIO.new(options))
        else options
        end
    end

    def options=(options)
      options = Util::HashKeysStringifier.stringify_keys!(options)
      HashValidator.new(options).validate_keys(*OPTIONS)
      self.headers = options['headers']
      self.status = options['status']
      if options.key?('body_chunks') then assign_chunks(options)
      else self.body = options['body']
      end
      self.exception = options['exception']
      @should_timeout = options['should_timeout']
    end

    def headers=(headers)
      @headers = headers.is_a?(Proc) ? headers : Util::Headers.normalize_response_headers(headers)
    end

    def body = @body || +''

    # What a streaming client is given one by one.
    def pieces
      return [body] unless @body_chunks && body == @body_chunks.join # which a callback may have changed

      @body_chunks
    end

    # A server sends no body after HEAD, nor with some statuses. As in WebMock 6.0.0 that goes for `body_chunks`
    # alone, and a `body` reaches the client all the same.
    def chunks_permitted?(method)
      code = status[0].to_i
      method != :head && code >= 200 && ![204, 205, 304].include?(code)
    end

    def withhold_chunks
      self.body = nil if @body_chunks
    end

    # Files are read once, here, so the stub can answer any number of requests.
    def body=(body)
      reject_body(body) unless body.nil? || BODY_TYPES.any? { |type| body.is_a?(type) }

      @body_chunks = nil
      @body = body.is_a?(IO) || body.is_a?(Pathname) ? body.read : body
      body.close if body.is_a?(IO)
    end

    def status = @status || [200, '']

    def status=(status)
      @status =
        case status
        when Integer then [status, '']
        when /\A\d+\z/ then [status.to_i, '']
        when false then nil
        else status
        end
      Response.warn_about_status(status) if @status.is_a?(String) || @status.is_a?(Symbol) || @status.is_a?(Float)
    end

    def exception=(exception)
      @exception =
        case exception
        when String then StandardError.new(exception)
        when Class then exception.new('Exception from WebMock')
        when Exception, Proc then exception
        end
    end

    def raise_error_if_any
      raise @exception if @exception
    end

    def should_timeout = @should_timeout == true

    def evaluate(request_signature)
      self.body = @body.call(request_signature) if @body.is_a?(Proc)
      self.headers = @headers.call(request_signature) if @headers.is_a?(Proc)
      self.status = @status.call(request_signature) if @status.is_a?(Proc)
      @should_timeout = @should_timeout.call(request_signature) if @should_timeout.is_a?(Proc)
      self.exception = @exception.call(request_signature) if @exception.is_a?(Proc)
      @body = @body.dup if @body.is_a?(String) # a callback may change it for this request
      self
    end

    def ==(other)
      body == other.body && headers == other.headers && status == other.status &&
        exception == other.exception && should_timeout == other.should_timeout
    end

    private

    def assign_chunks(options)
      raise ArgumentError, 'A stubbed response cannot have both body and body_chunks' if options.key?('body')

      chunks = options['body_chunks']
      raise ArgumentError, 'body_chunks must be an array of strings' unless chunks.is_a?(Array) && chunks.all?(String)

      chunks = chunks.map { |chunk| chunk.b.freeze }.freeze
      self.body = chunks.join.b
      @body_chunks = chunks
    end

    # Usually a hash meant as JSON.
    def reject_body(body)
      raise InvalidBody, "must be one of: #{BODY_TYPES}. '#{body.class}' given." unless body.is_a?(Hash)

      raise InvalidBody, "must be one of: #{BODY_TYPES}, but you've used a #{body.class}. Please convert it by " \
                         'calling .to_json .to_xml, or otherwise convert it to a string.'
    end

    def read_raw_response(io)
      socket = ::Net::BufferedIO.new(io).extend(AnyHTTPVersion)
      response = ::Net::HTTPResponse.read_new(socket)
      # curl has already put the chunks together, whatever the header says.
      transfer_encoding = response.delete('transfer-encoding')
      response.reading_body(socket, true) {} # rubocop:disable Lint/EmptyBlock -- reads the body into the response
      headers = response.each_header.to_h
      cookies = response.get_fields('set-cookie')
      headers['set-cookie'] = cookies if cookies # a cookie has commas of its own
      headers['transfer-encoding'] = transfer_encoding if transfer_encoding
      { headers:, body: response.read_body, status: [response.code.to_i, response.message] }
    ensure
      socket.close
    end
  end

  # `to_return { |request| ... }`: the whole response depends on the request.
  class DynamicResponse < Response
    attr_accessor :responder

    def initialize(responder) # rubocop:disable Lint/MissingSuper -- it has no parts until evaluated
      @responder = responder
    end

    def evaluate(request_signature) = Response.new(@responder.call(request_signature))
  end
end
