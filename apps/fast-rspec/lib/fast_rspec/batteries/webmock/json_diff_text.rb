# frozen_string_literal: true

require 'json'
require 'pp'

module WebMock
  # The differences between a declared JSON body and a request's, in words:
  #
  #   Body diff:
  #     total: expected 10, but the field was missing
  #     items[3]: expected "a", got "b"
  #
  # or both bodies, when that is shorter.
  class JsonDiffText
    PLAIN_NAME = /\A[\w-]+\z/

    # Collects what PP writes, whatever encodings the pieces are in.
    class Output
      attr_reader :text

      def initialize
        @text = +''
      end

      def <<(piece)
        @text << Util::Text.utf8(piece)
        self
      end
    end
    private_constant :Output

    # Anything a JSON document could not contain.
    def self.matchers?(value)
      case value
      when Hash then value.each_value.any? { |nested| matchers?(nested) }
      when Array then value.any? { |nested| matchers?(nested) }
      when String, Numeric, Symbol, true, false, nil then false
      else true
      end
    end

    def initialize(comparison, expected, actual)
      @comparison = comparison
      @expected = expected
      @actual = actual
    end

    # Nil when nothing differs.
    def to_s
      lines = differences('', @expected, @actual)
      return if lines.empty?

      fields = "Body diff:\n#{lines.map { |line| "  #{line}\n" }.join}"
      return fields if lines.one? || !json?(@expected)

      bodies = "Body mismatch:\n  Expected: #{show(@expected)}\n  Got:      #{show(@actual)}\n"
      bodies.length <= fields.length ? bodies : fields
    end

    private

    def differences(path, expected, actual)
      if expected.is_a?(Hash) && actual.is_a?(Hash) then hash_differences(path, expected, actual)
      elsif expected.is_a?(Array) && actual.is_a?(Array) then array_differences(path, expected, actual)
      elsif @comparison.same?(actual, expected) then []
      else [replaced(path, expected, actual)]
      end
    end

    def replaced(path, expected, actual)
      "#{path.empty? ? '(root)' : path}: expected #{show(expected)}, got #{show(actual)}"
    end

    def hash_differences(path, expected, actual)
      unexpected, common, missing = @comparison.split_keys(actual, expected)
      unexpected.map { |key| "#{field(path, key)}: unexpected field with value #{show(actual[key])}" } +
        common.flat_map { |key| differences(field(path, key), expected[key], actual[key]) } +
        missing.map { |key| "#{field(path, key)}: expected #{show(expected[key])}, but the field was missing" }
    end

    # One element more or less is named. With several, their places in one array would point at
    # other elements in the other, so elements are compared by place, or the arrays shown whole.
    def array_differences(path, expected, actual)
      pairs = @comparison.paired_indexes(actual, expected)
      return [replaced(path, expected, actual)] unless pairs

      edits = expected.size + actual.size - (2 * pairs.size)
      if edits > 1 then rearranged(path, expected, actual)
      else
        pairs.flat_map { |got, wanted| differences("#{path}[#{wanted}]", expected[wanted], actual[got]) } +
          single_edit(path, expected, actual, pairs)
      end
    end

    def single_edit(path, expected, actual, pairs)
      extra = ((0...actual.size).to_a - pairs.map(&:first)).map do |index|
        "#{path}[#{index}]: unexpected item with value #{show(actual[index])}"
      end
      extra + ((0...expected.size).to_a - pairs.map(&:last)).map do |index|
        "#{path}[#{index}]: expected #{show(expected[index])}, but the item was missing"
      end
    end

    def rearranged(path, expected, actual)
      whole = replaced(path, expected, actual)
      return [whole] unless expected.size == actual.size

      by_place = expected.zip(actual).each_with_index.filter_map do |(wanted, got), index|
        replaced("#{path}[#{index}]", wanted, got) if @comparison.changes(got, wanted).any?
      end
      by_place.sum(&:length) < whole.length ? by_place : [whole]
    end

    # A name that could be read as a path is quoted.
    def field(path, key)
      return "#{path}[#{Util::Text.utf8(key.inspect)}]" unless key.to_s.match?(PLAIN_NAME)

      path.empty? ? key.to_s : "#{path}.#{key}"
    end

    # Whether showing it as JSON hides nothing: no matcher, and no text in another encoding.
    def json?(value)
      case value
      when Hash then value.all? { |key, nested| json?(key) && json?(nested) }
      when Array then value.all? { |nested| json?(nested) }
      when String then json_text?(value)
      when Float then value.finite?
      when Numeric, Symbol, true, false, nil then true
      else false
      end
    end

    def json_text?(text) = text.valid_encoding? && (text.encoding == Encoding::UTF_8 || text.ascii_only?)

    def show(value) = json?(value) ? json(value) : ruby(value)

    # Keys in the same order in both bodies. Written out here, as a value may have a to_json of its own.
    def json(value)
      case value
      when Hash
        pairs = value.sort_by { |key, _| key.to_s }
        "{#{pairs.map { |key, nested| "#{json(key.to_s)}:#{json(nested)}" }.join(',')}}"
      when Array then "[#{value.map { |nested| json(nested) }.join(',')}]"
      when String, Symbol then ::JSON.generate([String.new(value.to_s)])[1..-2]
      when nil then 'null'
      else value.to_s
      end
    end

    def ruby(value)
      return 'a custom matcher' unless Kernel === value

      output = Output.new
      PP.singleline_pp(value, output)
      output.text
    end
  end
end
