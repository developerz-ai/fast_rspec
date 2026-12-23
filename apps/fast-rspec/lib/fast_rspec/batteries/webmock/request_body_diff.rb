# frozen_string_literal: true

module WebMock
  # Why a request's body does not match the one a stub or an assertion declares: field by field for
  # JSON, line by line for other text.
  class RequestBodyDiff
    # In a failed assertion more than this says less than the list of requests it takes the place of.
    # A list that is declared has these limits everywhere.
    MAX_VALUES = 128
    MAX_TEXT = 2000 # of a string or key, in bytes
    MAX_BODY = 16_384
    MAX_LENGTH = 2000 # of what is shown

    def initialize(request_signature, request_stub)
      @request_signature = request_signature
      @request_stub = request_stub
    end

    # What to change in the request's JSON to get the stub's: ['-', path, value], ['+', path, value]
    # and ['~', path, request value, stub value].
    def body_diff
      bodies = json_bodies || (return {})
      comparison.changes(*bodies).map { |sign, path, *values| [sign, joined(path), *values] }
    end

    def formatted = request_signature.json_headers? ? json_diff(json_bodies) : text_diff

    # Nil when the difference is not in the body, or cannot be shown in a few lines.
    def formatted_for_expectation
      return text_diff unless request_signature.json_headers?
      return if declared_body.is_a?(Hash) && declared_body.empty? # which matches any

      text = json_diff(json_bodies(limited: true))
      text if text && text.bytesize <= MAX_LENGTH
    end

    private

    attr_reader :request_signature, :request_stub # webmock-twirp reads them

    def declared_body = request_stub.request_pattern&.body_pattern&.pattern

    # What a string declares has to match to the byte, so 1 and 1.0 differ there.
    def comparison = JsonComparison.new(exact: declared_body.is_a?(String))

    def json_diff(bodies)
      actual, expected = bodies
      JsonDiffText.new(comparison, expected, actual).to_s if bodies
    end

    # The request's and the declared one, nil if one is not JSON or beyond the limits.
    def json_bodies(limited: declared_body.is_a?(Array))
      sent = request_signature.serialized_body
      return unless request_signature.json_headers? && sent.is_a?(String)

      catch(:none) { [sent, declared_body].map { |body| json(body, limited) } }
    rescue Util::Parsers::ParseError
      nil
    end

    def json(body, limited)
      if body.is_a?(String)
        throw :none if limited && body.bytesize > MAX_BODY
        body = Util::Parsers::JSON.parse(body)
      elsif !body.is_a?(Hash) && !body.is_a?(Array) then throw :none
      end
      limited && values_in(body) > MAX_VALUES ? throw(:none) : body
    end

    # Without end if one is a long text or nothing that JSON has.
    def values_in(json)
      case json
      when Hash then json.sum(1) { |key, value| values_in(key) - 1 + values_in(value) }
      when Array then json.sum(1) { |value| values_in(value) }
      when String then json.bytesize > MAX_TEXT ? Float::INFINITY : 1
      when Integer, Float, true, false, nil then 1
      else Float::INFINITY
      end
    end

    def joined(path)
      path.inject('') do |text, key|
        next "#{text}[#{key}]" if key.is_a?(Integer)

        text.empty? ? key.to_s : "#{text}.#{key}"
      end
    end

    def text_diff
      TextBodyDiff.new(declared_body, request_signature.serialized_body, request_signature.content_type).to_s
    end
  end
end
