# frozen_string_literal: true

module WebMock
  # Compares a request body. Hashes, arrays and partial hashes compare with the parsed body;
  # everything else with the raw one.
  class BodyPattern
    include RSpecMatcherDetector

    BODY_FORMATS = Util::ContentType::BODY_FORMATS

    attr_reader :pattern

    def initialize(pattern)
      @pattern =
        if pattern.is_a?(Hash) then Util::HashKeysStringifier.stringify_keys!(pattern, deep: true).sort.to_h
        else from_rspec_matcher(pattern) || pattern
        end
    end

    def matches?(body, content_type = '')
      if %r{^multipart/form-data}.match?(content_type)
        raise ArgumentError, 'WebMock does not support matching body for multipart/form-data requests yet :('
      end

      case @pattern
      when Hash then @pattern.empty? || same?(@pattern, parse(body, content_type), content_type)
      when Array then same?(@pattern, parse(body, content_type), content_type)
      when Matchers::HashArgumentMatcher then @pattern == parse(body, content_type)
      else (blank?(@pattern) && blank?(body)) || @pattern == body || @pattern === body # rubocop:disable Style/CaseEquality -- any matcher
      end
    end

    def to_s = @pattern.inspect

    private

    def blank?(value) = value.nil? || value == ''

    def parse(body, content_type)
      return if body.nil?

      case Util::ContentType.body_format(content_type)
      when :json then Util::Parsers::JSON.parse(body)
      when :xml then Util::Parsers::XML.parse(body)
      else Util::QueryMapper.query_to_values(body, notation: Config.instance.query_values_notation)
      end
    rescue Util::Parsers::ParseError
      nil
    end

    def same?(expected, actual, content_type)
      if expected.is_a?(Hash) && actual.is_a?(Hash) then same_hash?(expected, actual, content_type)
      elsif expected.is_a?(Array) && actual.is_a?(Array) then same_array?(expected, actual, content_type)
      else
        expected = Util::ValuesStringifier.stringify_values(expected) if Util::ContentType.url_encoded?(content_type)
        expected === actual # rubocop:disable Style/CaseEquality -- Regexps and matchers too
      end
    end

    def same_hash?(expected, actual, content_type)
      actual.size == expected.size &&
        expected.all? { |key, value| actual.key?(key) && same?(value, actual[key], content_type) }
    end

    def same_array?(expected, actual, content_type)
      actual.size == expected.size &&
        expected.zip(actual).all? { |value, element| same?(value, element, content_type) }
    end
  end
end
