# frozen_string_literal: true

module WebMock
  # What a stub or an assertion says about a request. Matching runs cheapest check first and the
  # user's block last.
  class RequestPattern
    attr_reader :method_pattern, :uri_pattern, :body_pattern, :headers_pattern, :with_block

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
      @with_block = block
      self
    end

    def matches?(request_signature)
      @method_pattern.matches?(request_signature.method) &&
        @uri_pattern.matches?(request_signature.uri) &&
        (@body_pattern.nil? || @body_pattern.matches?(request_signature.body, request_signature.content_type)) &&
        (@headers_pattern.nil? || @headers_pattern.matches?(request_signature.headers)) &&
        (@with_block.nil? || @with_block.call(request_signature))
    end

    def to_s
      "#{@method_pattern.to_s.upcase} #{@uri_pattern}" \
        "#{" with body #{@body_pattern}" if @body_pattern}" \
        "#{" with headers #{@headers_pattern}" if @headers_pattern}" \
        "#{' with given block' if @with_block}"
    end

    private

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

      options = Util::HashKeysStringifier.stringify_keys!(options, deep: true)
      HashValidator.new(options).validate_keys('body', 'headers', 'query', 'basic_auth')
      credentials = options['basic_auth']
      options['headers'] = (options['headers'] || {}).merge(authorization(credentials)) if credentials
      @body_pattern = BodyPattern.new(options['body']) if options.key?('body')
      @headers_pattern = HeadersPattern.new(options['headers']) if options.key?('headers')
      @uri_pattern.add_query_params(options['query']) if options.key?('query')
    end

    def authorization(credentials)
      unless credentials.is_a?(Array) && !credentials.empty? && credentials.all?(String)
        raise 'The basic_auth option value should be an array which contains 2 strings: username and password'
      end

      { 'Authorization' => Util::Headers.basic_auth_header(*credentials.first(2)) }
    end
  end
end
