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

    def initialize(comparison, expected, actual)
      @comparison = comparison
      @expected = expected
      @actual = actual
    end

    # Nil when nothing differs.
    def to_s
      changes = @comparison.changes(@actual, @expected)
      return if changes.empty?

      changes = changes.group_by { |_, path| outermost_list(path) }.flat_map do |path, edits|
        rearranged?(edits) || given_up?(path, edits.first) ? list_changes(path) : edits
      end
      fields = "Body diff:\n#{changes.map { |change| describe(*change) }.join}"
      return fields if changes.one? || !json?(@expected)

      bodies = "Body mismatch:\n  Expected: #{show(@expected)}\n  Got:      #{show(@actual)}\n"
      bodies.length <= fields.length ? bodies : fields
    end

    private

    # The path of what is in no list is its own.
    def outermost_list(path) = path.take_while { |key| !key.is_a?(Integer) }

    # One element more or less has a clear place. With several, the indexes are those of a list that is
    # half edited, and point at other elements in both bodies, but for blank ones that were compared where
    # they are.
    def rearranged?(edits)
      edits.size > 1 && edits.any? do |sign, path, *values|
        path.last.is_a?(Integer) && !(sign == '~' && values.all? { |value| @comparison.blank?(value) })
      end
    end

    # Two lists that JsonComparison has not compared to the end.
    def given_up?(path, (_, changed, *values)) = changed == path && values.size == 2 && values.all?(Array)

    # What is in the same place in both lists, or the lists as a whole if that is shorter.
    def list_changes(path)
      actual, expected = [@actual, @expected].map { |body| path.empty? ? body : body.dig(*path) }
      whole = ['~', path, actual, expected]
      return [whole] unless actual.size == expected.size && json?(expected)

      by_place = actual.zip(expected).each_with_index.filter_map do |(got, wanted), index|
        ['~', [*path, index], got, wanted] unless @comparison.equal_json?(got, wanted)
      end
      by_place.any? && by_place.sum { |change| describe(*change).length } < describe(*whole).length ? by_place : [whole]
    end

    def describe(sign, path, value, expected = nil)
      kind = path.last.is_a?(Integer) ? 'item' : 'field'
      text = case sign
             when '~' then "expected #{show(expected)}, got #{show(value)}"
             when '+' then "expected #{show(value)}, but the #{kind} was missing"
             else "unexpected #{kind} with value #{show(value)}"
             end
      "  #{path.empty? ? '(root)' : name(path)}: #{text}\n"
    end

    # A key that could be read as a path is quoted.
    def name(path)
      path.inject('') do |name, key|
        next "#{name}[#{show(key)}]" unless key.is_a?(String) && key.match?(PLAIN_NAME)

        name.empty? ? key : "#{name}.#{key}"
      end
    end

    # Whether showing it as JSON hides nothing: no matcher, and no text in another encoding.
    def json?(value)
      case value
      when Hash then value.all? { |key, nested| key.is_a?(String) && json?(key) && json?(nested) }
      when Array then value.all? { |nested| json?(nested) }
      when String then json_text?(value)
      when Float then value.finite?
      when Integer, true, false, nil then true
      else false
      end
    end

    def json_text?(text) = text.valid_encoding? && (text.encoding == Encoding::UTF_8 || text.ascii_only?)

    def show(value) = json?(value) ? json(value) : ruby(value)

    # Keys in the same order in both bodies. Written out here, as a value may have a to_json of its own.
    def json(value)
      case value
      when Hash
        pairs = value.sort_by(&:first)
        "{#{pairs.map { |key, nested| "#{json(key)}:#{json(nested)}" }.join(',')}}"
      when Array then "[#{value.map { |nested| json(nested) }.join(',')}]"
      else ::JSON.generate([value.is_a?(String) ? String.new(value) : value])[1..-2]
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
