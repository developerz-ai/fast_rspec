# frozen_string_literal: true

module WebMock
  # What a stub or an assertion says about a request. Matching runs cheapest check first and the
  # user's block last.
  class RequestPattern
    attr_reader :method_pattern, :uri_pattern, :body_pattern, :headers_pattern, :with_block

    # Whether it decides what a stub answers, rather than what an assertion counts.
    attr_accessor :for_stub

    def initialize(method, uri, options = {})
      @method_pattern = MethodPattern.new(method)
      @uri_pattern = create_uri_pattern(uri)
      @body_pattern = nil
      @headers_pattern = nil
      @with_block = nil
      assign_options(options)
    end

    def with(options = {}, &block)
      if options.empty? && !block
        raise ArgumentError, '#with method invoked with no arguments. Either options hash or block must be ' \
                             'specified. Created a block with do..end? Try creating it with curly braces {} instead.'
      end

      assign_options(options)
      @with_block = block if block
      self
    end

    def matches?(request_signature)
      @method_pattern.matches?(request_signature.method) &&
        @uri_pattern.matches?(request_signature.uri) &&
        body_match?(request_signature) &&
        headers_match?(request_signature) &&
        (@with_block.nil? || @with_block.call(request_signature))
    end

    def to_s
      "#{@method_pattern.to_s.upcase} #{@uri_pattern}" \
        "#{" with body #{@body_pattern}" if @body_pattern}" \
        "#{" with headers #{@headers_pattern}" if @headers_pattern}" \
        "#{' with given block' if @with_block}"
    end

    # Also what the snippets and hints ask.
    def headers_match?(signature)
      return true if @headers_pattern.nil? || @headers_pattern.matches?(signature.headers)

      signature.boundary_generated && @headers_pattern.matches?(signature.headers_without_boundary)
    end

    private

    # An uploaded file is compared by content, and as the object it is: `with(body: File)`.
    def body_match?(signature)
      return true if @body_pattern.nil?

      @body_pattern.matches?(signature.serialized_body, signature.content_type) ||
        (signature.serialized? && !@body_pattern.parsed? &&
          @body_pattern.matches?(signature.body, signature.content_type))
    end

    def create_uri_pattern(uri)
      case uri
      when Regexp then URIRegexpPattern.new(uri)
      when String, Util::URI, ::URI::Generic then URIStringPattern.new(uri.to_s)
      else
        if template?(uri) then URIAddressablePattern.new(uri)
        elsif uri.respond_to?(:call) then URICallablePattern.new(uri)
        elsif uri.respond_to?(:to_str) then URIStringPattern.new(uri.to_str)
        else
          raise ArgumentError, 'URI should be a String, Regexp, Addressable::Template, a callable object, ' \
                               "or respond to #to_str. Got: #{uri.class}"
        end
      end
    end

    # By shape: naming Addressable::Template here would load the gem.
    def template?(uri) = uri.respond_to?(:pattern) && uri.respond_to?(:match)

    def assign_options(options)
      return if options.empty?

      options = Util::HashKeysStringifier.stringify_keys!(options)
      HashValidator.new(options).validate_keys('body', 'headers', 'query', 'basic_auth')
      add_basic_auth(options) if options['basic_auth']
      @body_pattern = BodyPattern.new(options['body']) if options.key?('body')
      @headers_pattern = HeadersPattern.build(options['headers']) if options.key?('headers')
      return unless options.key?('query')

      @uri_pattern.add_query_params(Util::HashKeysStringifier.stringify_keys!(options['query'], deep: true))
    end

    def add_basic_auth(options)
      headers = options['headers']
      if PartialHash.from(headers)
        raise ArgumentError, "basic_auth can't be combined with headers given as hash_including or hash_excluding. " \
                             'With hash_including, put the Authorization header in it instead.'
      end

      options['headers'] = (Util::Headers.normalize_headers(headers) || {}).merge(authorization(options['basic_auth']))
    end

    def authorization(credentials)
      unless credentials.is_a?(Array) && !credentials.empty? && credentials.all?(String)
        raise 'The basic_auth option value should be an array which contains 2 strings: username and password'
      end

      # Without a password the colon stays, as clients send it: an API key is often the user alone.
      { 'Authorization' => Util::Headers.basic_auth_header(*credentials.values_at(0, 1)) }
    end
  end
end
