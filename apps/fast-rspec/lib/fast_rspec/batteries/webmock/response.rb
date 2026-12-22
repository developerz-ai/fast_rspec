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

    attr_reader :headers, :exception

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
      HashValidator.new(options).validate_keys('headers', 'status', 'body', 'exception', 'should_timeout')
      self.headers = options['headers']
      self.status = options['status']
      self.body = options['body']
      self.exception = options['exception']
      @should_timeout = options['should_timeout']
    end

    def headers=(headers)
      @headers = headers.is_a?(Proc) ? headers : Util::Headers.normalize_headers(headers)
    end

    def body = @body || +''

    # Files are read once, here, so the stub can answer any number of requests.
    def body=(body)
      reject_body(body) unless body.nil? || BODY_TYPES.any? { |type| body.is_a?(type) }

      @body = body.is_a?(IO) || body.is_a?(Pathname) ? body.read : body
      body.close if body.is_a?(IO)
    end

    def status = @status || [200, '']

    def status=(status)
      @status = status.is_a?(Integer) ? [status, ''] : status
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
      self
    end

    def ==(other)
      body == other.body && headers == other.headers && status == other.status &&
        exception == other.exception && should_timeout == other.should_timeout
    end

    private

    # Usually a hash meant as JSON.
    def reject_body(body)
      raise InvalidBody, "must be one of: #{BODY_TYPES}. '#{body.class}' given." unless body.is_a?(Hash)

      raise InvalidBody, "must be one of: #{BODY_TYPES}, but you've used a #{body.class}. Please convert it by " \
                         'calling .to_json .to_xml, or otherwise convert it to a string.'
    end

    def read_raw_response(io)
      socket = ::Net::BufferedIO.new(io)
      response = ::Net::HTTPResponse.read_new(socket)
      # curl has already put the chunks together, whatever the header says.
      transfer_encoding = response.delete('transfer-encoding')
      response.reading_body(socket, true) {} # rubocop:disable Lint/EmptyBlock -- reads the body into the response
      headers = response.each_header.to_h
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
