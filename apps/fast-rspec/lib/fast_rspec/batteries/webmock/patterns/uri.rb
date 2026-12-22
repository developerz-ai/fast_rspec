# frozen_string_literal: true

module WebMock
  # rspec-mocks' argument matchers are recognized by name, so rspec-mocks need not be loaded.
  module RSpecMatcherDetector
    RSPEC_MATCHER = /R?Spec::Mocks::ArgumentMatchers::(\w+)/

    def rspec_matcher_type(matcher) = matcher.class.name&.slice(RSPEC_MATCHER, 1)

    # Our equivalent of an rspec-mocks partial hash, nil for anything else.
    def from_rspec_matcher(matcher)
      case rspec_matcher_type(matcher)
      when 'HashIncludingMatcher' then Matchers::HashIncludingMatcher.from_rspec_matcher(matcher)
      when 'HashExcludingMatcher' then Matchers::HashExcludingMatcher.from_rspec_matcher(matcher)
      end
    end
  end

  class URIPattern
    include RSpecMatcherDetector

    def initialize(pattern)
      @pattern = pattern
      @query_params = nil
    end

    def add_query_params(query_params)
      @query_params = query_matcher(query_params)
    end

    def matches?(uri) = pattern_matches?(uri) && query_params_matches?(uri)

    def to_s
      return pattern_inspect unless @query_params

      "#{pattern_inspect} with query params #{@query_params.inspect}"
    end

    private

    def query_matcher(params)
      case params
      when Hash, Matchers::HashArgumentMatcher then params
      when nil, String then query_values(params)
      when :any, Matchers::AnyArgMatcher then Matchers::AnyArgMatcher.new(nil)
      else
        return Matchers::AnyArgMatcher.new(nil) if rspec_matcher_type(params) == 'AnyArgMatcher'

        from_rspec_matcher(params) ||
          raise(ArgumentError, 'Query should be a String, Hash, :any, nil, or a hash_including or ' \
                               "hash_excluding matcher. Got: #{params.class}")
      end
    end

    def any_query? = @query_params.is_a?(Matchers::AnyArgMatcher)

    def reject_any_with_query
      raise ArgumentError, "query: :any can't be combined with a query in the URI #{pattern_inspect}, " \
                           'because no request would match. Remove the query from the URI.'
    end

    def query_values(query)
      Util::QueryMapper.query_to_values(query, notation: Config.instance.query_values_notation)
    end

    def query_params_matches?(uri) = @query_params.nil? || @query_params == query_values(uri.query)

    def pattern_inspect = @pattern.inspect
  end

  class URICallablePattern < URIPattern
    private

    def pattern_matches?(uri) = @pattern.call(uri)
  end

  class URIRegexpPattern < URIPattern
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

    private

    def pattern_matches?(uri)
      uri = Util::URI.wrap(uri)
      uri = uri.omit(:query) if @query_params
      uri.variations.any? { |variation| template_matches?(variation) }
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

    # Exact params join the URI itself; partial ones are checked beside it.
    def add_query_params(query_params)
      super
      if @query_params.is_a?(Hash)
        notation = Config.instance.query_values_notation
        values = (query_values(@pattern.query) || {}).to_h.merge(@query_params)
        @pattern.query = Util::QueryMapper.values_to_query(values, notation:)
        @query_params = nil
      elsif any_query? && @pattern.query
        reject_any_with_query
      end
    end

    private

    def pattern_matches?(uri)
      uri = Util::URI.wrap(uri)
      @pattern.normalized_string == (@query_params ? uri.normalized_resource : uri.normalized_string)
    rescue Util::URI::InvalidURIError
      false
    end

    def pattern_inspect = Util::URI.strip_default_port_from_uri_string(@pattern.to_s)
  end
end
