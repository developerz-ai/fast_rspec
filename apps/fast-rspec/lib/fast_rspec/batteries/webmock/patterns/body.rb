# frozen_string_literal: true

module WebMock
  # Compares a request body. Hashes, arrays and partial hashes compare with the parsed body;
  # everything else with the raw one.
  class BodyPattern
    BODY_FORMATS = Util::ContentType::BODY_FORMATS
    MULTIPART = %r{^multipart/form-data}

    attr_reader :pattern

    def initialize(pattern)
      @pattern =
        case pattern
        when Hash then Util::HashKeysStringifier.stringify_keys!(pattern, deep: true).sort.to_h
        when Array then Util::HashKeysStringifier.stringify_keys!(pattern, deep: true)
        else PartialHash.from(pattern) || pattern
        end
    end

    def matches?(body, content_type = '')
      return multipart_matches?(body) if MULTIPART.match?(content_type)
      return parsed_matches?(body, content_type) if parsed?

      (blank?(@pattern) && blank?(body)) || @pattern == body || pattern_matches?(body)
    end

    # Whether the body is read as JSON, XML or a form first.
    def parsed? = @pattern.is_a?(Hash) || @pattern.is_a?(Array) || @pattern.is_a?(Matchers::HashArgumentMatcher)

    # {} and hash_including({}).
    def matches_everything?
      case @pattern
      when Hash then @pattern.empty?
      when Matchers::HashArgumentMatcher then @pattern.matches_everything?
      else false
      end
    end

    def to_s = Util::Text.utf8(@pattern.inspect)

    private

    def blank?(value) = value.nil? || value == ''

    def parsed_matches?(body, content_type)
      return true if matches_everything?

      actual = parse(body, content_type)
      return @pattern == actual if @pattern.is_a?(Matchers::HashArgumentMatcher)

      same?(@pattern, actual, form: Util::ContentType.url_encoded?(content_type))
    end

    # Its fields are not parsed, so only the raw bytes can be compared.
    def multipart_matches?(body)
      raise ArgumentError, 'WebMock does not support matching body for multipart/form-data requests yet :(' if parsed?
      raise ArgumentError, 'WebMock could not record this multipart body to match against' if body.nil?

      @pattern.is_a?(String) ? @pattern.b == body.b : pattern_matches?(body)
    end

    # An uploaded file comes as bytes, and a body with one in it is no valid text. A Regexp is asked with
    # the body as it is first, as a subclass may compare bytes, and then with the text in it.
    def pattern_matches?(body)
      @pattern === body # rubocop:disable Style/CaseEquality -- any matcher
    rescue ArgumentError, EncodingError
      raise unless @pattern.is_a?(Regexp) && body.is_a?(String) && !text?(body)

      text_matches?(@pattern.encoding == Encoding::BINARY ? body.b : body.dup.force_encoding(Encoding::UTF_8).scrub)
    end

    def text?(body) = body.encoding != Encoding::BINARY && body.valid_encoding?

    def text_matches?(text)
      @pattern === text # rubocop:disable Style/CaseEquality -- as above
    rescue Encoding::CompatibilityError
      false
    end

    def parse(body, content_type)
      return if body.nil?

      case Util::ContentType.body_format(content_type)
      when :json then Util::Parsers::JSON.parse(body)
      when :xml then Util::Parsers::XML.parse(body)
      else form_values(body)
      end
    rescue Util::Parsers::ParseError
      nil
    end

    def form_values(body)
      return unless body.dup.force_encoding(Encoding::UTF_8).valid_encoding?

      Util::QueryMapper.query_to_values(body, notation: Config.instance.query_values_notation)
    end

    # Of a large body this looks at every value, so it makes nothing on the way.
    def same?(expected, actual, form:)
      if Hash === expected && Hash === actual then same_hash?(expected, actual, form:)
      elsif Array === expected && Array === actual then same_array?(expected, actual, form:)
      else
        expected = Util::ValuesStringifier.stringify_values(expected) if form
        expected === actual # rubocop:disable Style/CaseEquality -- Regexps and matchers too
      end
    end

    def same_hash?(expected, actual, form:)
      actual.size == expected.size &&
        expected.all? { |key, value| actual.key?(key) && same?(value, actual[key], form:) }
    end

    def same_array?(expected, actual, form:)
      actual.size == expected.size &&
        expected.each_with_index.all? { |value, index| same?(value, actual[index], form:) }
    end
  end
end
