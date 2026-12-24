# frozen_string_literal: true

module VCR
  # What makes two requests the same.
  class RequestMatcherRegistry
    DEFAULT_MATCHERS = %i[method uri].freeze

    Matcher = Struct.new(:callable) do
      def matches?(real, recorded) = callable.call(real, recorded)

      def key = nil
    end

    # A built-in matcher compares one property, which is worked out once per request instead of
    # once per comparison.
    class PropertyMatcher < Matcher
      attr_reader :key

      def initialize(key)
        @key = key
        super(->(real, recorded) { key.call(real) == key.call(recorded) })
      end
    end

    class URIWithoutParamsMatcher
      attr_reader :params_to_ignore

      def initialize(params)
        @params_to_ignore = params
      end

      def call(real, recorded) = partial_uri_from(real) == partial_uri_from(recorded)

      # Always the same one, by which the registry knows it when it gets a name.
      def to_proc = @to_proc ||= method(:call).to_proc

      def partial_uri_from(request)
        uri = request.parsed_uri
        return uri unless uri.query

        kept = uri.query.split('&').filter_map do |param|
          name, value = param.split('=')
          name = name.to_s.delete_suffix('[]')
          [name, value].join('=') unless params_to_ignore.include?(name)
        end
        uri.query = kept.empty? ? nil : kept.join('&')
        uri
      end
    end

    def initialize
      @without_params = {}
      @registry = property_matchers
    end

    def register(name, &block)
      if @registry.key?(name)
        warn "WARNING: There is already a VCR request matcher registered for #{name.inspect}. Overriding it."
      end
      without_params = @without_params.each_value.find { |matcher| matcher.to_proc.equal?(block) }
      @registry[name] = matcher_for(without_params || block)
    end

    def [](matcher)
      @registry.fetch(matcher) do
        next matcher_for(matcher) if matcher.respond_to?(:call)

        raise Errors::UnregisteredMatcherError,
              "There is no matcher registered for #{matcher.inspect}. " \
              "Did you mean one of #{@registry.keys.map(&:inspect).join(', ')}?"
      end
    end

    # The same object for the same names, so it also works as an options value that is compared.
    def uri_without_params(*ignores)
      @without_params[ignores] ||= URIWithoutParamsMatcher.new(ignores.map(&:to_s))
    end
    alias uri_without_param uri_without_params

    private

    def matcher_for(callable)
      return Matcher.new(callable) unless callable.is_a?(URIWithoutParamsMatcher)

      PropertyMatcher.new(->(request) { comparable(callable.partial_uri_from(request)) })
    end

    def property_matchers
      {
        method: :method.to_proc,
        uri: of_uri { |uri| comparable(uri) },
        body: :body.to_proc,
        headers: :headers.to_proc,
        host: of_uri { |uri| uri.host.chomp('.') },
        path: of_uri(&:path),
        query: of_uri { |uri| VCR.configuration.query_parser.call(uri.query.to_s) },
        body_as_json: ->(request) { json_or_text(request.body) }
      }.transform_values { |property| PropertyMatcher.new(property) }
    end

    def of_uri = ->(request) { yield request.parsed_uri }

    # URI's `==` normalizes both sides every time.
    def comparable(uri) = uri.is_a?(::URI::Generic) ? [uri.class, uri.normalize.to_s] : uri

    def json_or_text(body)
      require 'json'
      [:json, ::JSON.parse(body)]
    rescue ::JSON::ParserError
      [:text, body]
    end
  end
end
