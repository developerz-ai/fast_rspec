# frozen_string_literal: true

module WebMock
  class URIPattern
    def initialize(pattern)
      @pattern = pattern
      @query_params = nil
    end

    def add_query_params(query_params)
      @query_params = query_matcher(query_params)
    end

    def matches?(uri) = pattern_matches?(uri) && query_params_matches?(uri)

    # Whether that runs code of the user's: a lambda, or a matcher of their own in the query.
    def custom? = custom_matcher?(@query_params)

    def to_s
      return Util::Text.utf8(pattern_inspect) unless @query_params

      Util::Text.utf8("#{pattern_inspect} with query params #{@query_params.inspect}")
    end

    # The first argument of the stub_request that declares this pattern.
    def to_ruby = "\"#{pattern_inspect}\""

    # The `query:` option that goes with it, if any.
    def query_to_ruby
      return if @query_params.nil?
      return ':any' if any_query?

      # Pairs, in :flat_array notation, are given as a string.
      pairs = @query_params.is_a?(Array)
      (pairs ? Util::QueryMapper.values_to_query(@query_params, notation: :flat_array) : @query_params).inspect
    end

    private

    def custom_matcher?(value)
      case value
      when Hash then value.each_value.any? { |nested| custom_matcher?(nested) }
      when Array then value.any? { |nested| custom_matcher?(nested) }
      when Matchers::HashArgumentMatcher then custom_matcher?(value.expected)
      when String, Regexp, Matchers::AnyArgMatcher, nil then false
      else true
      end
    end

    # A request's query has only strings.
    def query_matcher(params)
      case params
      when Hash, Matchers::HashArgumentMatcher then Util::ValuesStringifier.stringify_values(params)
      when nil, String then query_values(params)
      when :any, Matchers::AnyArgMatcher then Matchers::AnyArgMatcher.new(nil)
      else
        return Matchers::AnyArgMatcher.new(nil) if Util::NestedMatchers.rspec_type(params) == 'AnyArgMatcher'

        partial_hash(params)
      end
    end

    def partial_hash(params)
      matcher = PartialHash.from(params)
      return Util::ValuesStringifier.stringify_values(matcher) if matcher

      raise ArgumentError, 'Query should be a String, Hash, :any, nil, or a hash_including or ' \
                           "hash_excluding matcher. Got: #{params.class}"
    end

    def any_query? = @query_params.is_a?(Matchers::AnyArgMatcher)

    def reject_any_with_query
      raise ArgumentError, "query: :any can't be combined with a query in the URI #{pattern_inspect}, " \
                           'because no request would match. Remove the query from the URI.'
    end

    # Pairs in the order the URI has them once normalized, so any order matches.
    def query_values(query)
      notation = Config.instance.query_values_notation
      values = Util::QueryMapper.query_to_values(query, notation:)
      values.is_a?(Array) ? Util::URI.sort_query_values(values) : values
    end

    def query_params_matches?(uri) = @query_params.nil? || same_values?(@query_params, query_values(uri.query))

    # Plain values are equal or not; only partial hashes and lists among them match more than one.
    def same_values?(expected, actual)
      case [expected, actual]
      in [Hash, Hash]
        expected.size == actual.size &&
          expected.all? { |key, value| actual.key?(key) && same_values?(value, actual[key]) }
      in [Array, Array]
        expected.size == actual.size && expected.zip(actual).all? { |pair| same_values?(*pair) }
      else
        Util::NestedMatchers.partial?(expected) ? expected === actual : expected == actual # rubocop:disable Style/CaseEquality -- rspec-mocks' have only that
      end
    end

    def pattern_inspect = @pattern.inspect
  end

  class URICallablePattern < URIPattern
    def custom? = true

    private

    def pattern_matches?(uri) = @pattern.call(uri)
  end

  class URIRegexpPattern < URIPattern
    def to_ruby = @pattern.inspect

    private

    def pattern_matches?(uri)
      Util::URI.wrap(uri).variations.any? { |variation| variation.match?(@pattern) }
    end
  end

  # An RFC 6570 template, Addressable's or ours.
  class URIAddressablePattern < URIPattern
    @warned = false

    class << self
      attr_accessor :warned
    end

    # With query params, the template describes only what is before the "?".
    def add_query_params(query_params)
      super
      reject_any_with_query if any_query? && @pattern.pattern.gsub(/\{[^}]*\}/, '').include?('?')
      return if URIAddressablePattern.warned

      URIAddressablePattern.warned = true
      warn 'WebMock warning: ignoring query params in RFC 6570 template and checking them with WebMock'
    end

    def to_ruby = "Addressable::Template.new(#{@pattern.pattern.inspect})"

    private

    def pattern_matches?(uri)
      uri = Util::URI.wrap(uri)
      uri = uri.omit(:query) if @query_params
      uri.variations.any? { |variation| template_matches?(variation) } ||
        Util::URI.variations_with_encoded_query(uri).any? { |variation| template_matches?(variation) }
    end

    # A decoded variation can hold bytes no URI may contain.
    def template_matches?(variation)
      variation = variation.dup.force_encoding(Encoding::UTF_8)
      variation.valid_encoding? && template.match(variation)
    rescue StandardError => e
      raise unless e.class.name.end_with?('InvalidURIError')
    end

    def template
      @template ||= full_uri? ? @pattern : @pattern.class.new("http://#{@pattern.pattern}")
    end

    # "{+base}/users" can expand to a scheme as well.
    def full_uri? = @pattern.pattern.include?('://') || @pattern.pattern.start_with?('{+')

    def pattern_inspect = @pattern.pattern.inspect
  end

  class URIStringPattern < URIPattern
    def initialize(pattern)
      super(Util::URI.normalize_uri(pattern))
    end

    # Exact params join those of the URI itself; the ones that hold a partial hash, and partial
    # params, are checked beside it.
    def add_query_params(query_params)
      declared = @query_params
      super
      if @query_params.is_a?(Hash) then merge_query((declared.is_a?(Hash) ? declared : uri_query).merge(@query_params))
      elsif any_query? && (@pattern.query || declared.is_a?(Hash)) then reject_any_with_query
      end
    end

    # Whether the URIs would be the same but for a slash at the end of the path: :added when
    # the request's has it, :removed when the pattern's does.
    def trailing_slash_difference(uri)
      uri = Util::URI.wrap(uri)
      return if uri.path.empty? || uri.path == '/'

      added = uri.path.end_with?('/')
      other = uri.dup
      other.path = added ? uri.path.delete_suffix('/') : "#{uri.path}/"
      return unless same_uri?(other)

      added ? :added : :removed
    end

    private

    def uri_query = (query_values(@pattern.query) || {}).to_h

    def merge_query(values)
      if Util::NestedMatchers.any?(values)
        @pattern.query = nil
        @query_params = values
      else
        @pattern.query = Util::QueryMapper.values_to_query(values, notation: Config.instance.query_values_notation)
        @query_params = nil
      end
    end

    def pattern_matches?(uri)
      same_uri?(Util::URI.wrap(uri))
    rescue Util::URI::InvalidURIError
      false
    end

    def same_uri?(uri)
      @pattern.normalized_string == (@query_params ? uri.normalized_resource : uri.normalized_string)
    end

    def pattern_inspect = Util::URI.strip_default_port_from_uri_string(@pattern.to_s)
  end
end
