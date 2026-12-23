# frozen_string_literal: true

module WebMock
  # A request pattern and the responses it gets, in the order they were declared.
  class RequestStub
    attr_accessor :request_pattern

    # A stub that would match the given request; error messages print it as a suggestion.
    def self.from_request_signature(signature)
      stub = new(signature.method, signature.uri.to_s)
      stub.with(body: readable_body(signature)) unless signature.body.to_s == ''
      stub.with(headers: signature.headers) unless signature.headers.nil? || signature.headers.empty?
      stub
    end

    # A form that is no text, or repeats what :flat notation allows once, stays as it is.
    def self.readable_body(signature)
      body = signature.serialized_body
      return body unless signature.url_encoded? && body.is_a?(String)
      return body unless body.dup.force_encoding(Encoding::UTF_8).valid_encoding?

      Util::QueryMapper.query_to_values(body, notation: Config.instance.query_values_notation)
    rescue ArgumentError
      body
    end
    private_class_method :readable_body

    def initialize(method, uri)
      @request_pattern = RequestPattern.new(method, uri)
      @request_pattern.for_stub = true
      @sequences = []
      @lock = Mutex.new
    end

    def with(params = {}, &)
      @request_pattern.with(params, &)
      self
    end

    def to_return(*responses, &block)
      raise ArgumentError, '#to_return does not accept both responses and a block' if block && !responses.empty?

      add_responses(block ? [block] : declared(responses, 'response', '#to_return'))
    end
    alias and_return to_return

    def to_return_json(*responses)
      raise ArgumentError, '#to_return_json does not support passing a block' if block_given?

      add_responses(declared(responses, 'response', '#to_return_json').map { |response| as_json(response) })
    end
    alias and_return_json to_return_json

    def to_rack(app, _options = {})
      @sequences << ResponsesSequence.new([RackResponse.new(app)])
      self
    end

    def to_raise(*exceptions)
      exceptions = declared(exceptions, 'exception', '#to_raise')
      exceptions.each do |exception|
        next if raisable?(exception)

        raise ArgumentError, "#{exception.inspect} is not a valid exception for #to_raise"
      end
      add_responses(exceptions.map { |exception| { exception: } })
    end
    alias and_raise to_raise

    def to_timeout = add_responses([{ should_timeout: true }])
    alias and_timeout to_timeout

    # Between responses it only reads well. With a block, the stub goes to that, as with any object.
    def then
      block_given? ? yield(self) : self
    end

    def times(number)
      raise 'times(N) accepts integers >= 1 only' unless number.is_a?(Integer) && number >= 1

      if @sequences.empty?
        raise 'Invalid WebMock stub declaration. times(N) can be declared only after response declaration.'
      end

      @sequences.last.times_to_repeat += number - 1
      self
    end

    def response
      @lock.synchronize do
        @sequences.shift if @sequences.size > 1 && @sequences.first.end?
        @sequences.empty? ? Response.new : @sequences.first.next_response
      end
    end

    def has_responses? = !@sequences.empty?

    def matches?(request_signature) = @request_pattern.matches?(request_signature)

    def to_s = @request_pattern.to_s

    private

    # Mistakes show where the stub is written, rather than in the request that gets it.
    def declared(values, kind, method)
      values = values.flatten
      raise ArgumentError, "#{method} requires at least one #{kind}" if values.empty?
      raise ArgumentError, "nil is not a valid #{kind} for #{method}" if values.any?(NilClass)

      values
    end

    def raisable?(exception)
      exception.is_a?(String) || exception.is_a?(Exception) || (exception.is_a?(Class) && exception <= Exception)
    end

    def add_responses(declarations)
      @sequences << ResponsesSequence.new(declarations.map { |options| ResponseFactory.response_for(options) })
      self
    end

    def as_json(response)
      if response.key?(:body_chunks) || response.key?('body_chunks')
        raise ArgumentError, 'Use #to_return with body_chunks to stream a response'
      end

      body = response[:body]
      json = body.respond_to?(:call) ? lazy_json(body) : json_text(body)
      response.merge(headers: { content_type: 'application/json' }.merge(response[:headers].to_h), body: json)
    end

    def lazy_json(body)
      takes_request = body.respond_to?(:arity) && body.arity == 1
      ->(request) { json_text(takes_request ? body.call(request) : body.call) }
    end

    # Strings and files are taken to hold JSON already.
    def json_text(body)
      return body if body.is_a?(String) || body.is_a?(IO) || body.is_a?(Pathname)

      require 'json'
      body.to_json
    end
  end
end
