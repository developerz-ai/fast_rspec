# frozen_string_literal: true

module WebMock
  # A line by line diff of two texts, for bodies where one or a few lines differ.
  class TextBodyDiff
    HEADER = 'Body diff (- expected, + actual):'
    TEXT_TYPES = %r{\A(?:text/.+|.+/(?:.+\+)?(?:xml|yaml)|application/(?:x-yaml|javascript|graphql))\z}
    CONTROL = /[[:cntrl:]&&[^\t]]/
    MAX_BYTES = 65_536 # of a body
    MAX_LINES = 1000
    MAX_CHANGES = 8
    MAX_LENGTH = 2000 # of what is shown, in bytes

    def initialize(expected, actual, content_type)
      @expected = expected
      @actual = actual
      @content_type = content_type
    end

    # Nil when they are no text, differ in nearly everything or not at all.
    def to_s
      expected, actual = [@expected, @actual].map { |body| lines(body) } if text_type?
      return unless expected && actual && [expected, actual].any? { |lines| lines.size > 1 }

      diff = hunks(expected, actual)&.join.to_s
      "#{HEADER}\n#{diff}" if diff.bytesize.between?(1, MAX_LENGTH)
    end

    private

    def text_type?
      type = Util::ContentType.media_type(@content_type)
      type.empty? || TEXT_TYPES.match?(type)
    end

    def lines(body)
      lines = text(body)&.lines(chomp: true)
      lines if lines && lines.size <= MAX_LINES && lines.grep(CONTROL).empty?
    end

    # In UTF-8, as the message is. Nil for what is no text: bytes have to be UTF-8 to be some.
    def text(body)
      return unless body.is_a?(String) && body.bytesize <= MAX_BYTES

      utf8 = body.encoding == Encoding::BINARY ? body.dup.force_encoding(Encoding::UTF_8) : body.encode(Encoding::UTF_8)
      utf8 if utf8.valid_encoding?
    rescue EncodingError
      nil
    end

    # The changed lines between each two common ones, nil when there are too many of them.
    def hunks(expected, actual)
      hunks = []
      from = to = common_lines(expected, actual, 0, 0)
      changes = 0
      while from < expected.size || to < actual.size
        removed, added = next_change(expected, actual, from, to)
        changes += removed + added
        return if changes > MAX_CHANGES

        hunks << hunk(expected, actual, from...(from + removed), to...(to + added))
        from += removed
        to += added
        common = common_lines(expected, actual, from, to)
        from += common
        to += common
      end
      hunks
    end

    def common_lines(expected, actual, from, to)
      count = 0
      count += 1 while from + count < expected.size && expected[from + count] == actual[to + count]
      count
    end

    # The fewest lines to leave out on either side for the texts to go on alike.
    def next_change(expected, actual, from, to)
      (1..MAX_CHANGES).each do |total|
        total.downto(0) do |removed|
          left = from + removed
          right = to + total - removed
          next if left > expected.size || right > actual.size
          return [removed, total - removed] if resumes?(expected, actual, left, right)
        end
      end
      [MAX_CHANGES + 1, 0]
    end

    def resumes?(expected, actual, left, right)
      return left == expected.size && right == actual.size if left == expected.size || right == actual.size

      expected[left] == actual[right]
    end

    def hunk(expected, actual, removed, added)
      "@@ -#{place(removed)} +#{place(added)} @@\n" \
        "#{expected[removed].map { |line| "-#{line}\n" }.join}#{actual[added].map { |line| "+#{line}\n" }.join}"
    end

    # As unified diffs count: the first line and how many, where one is left out.
    def place(range)
      return "#{range.begin},0" if range.none?

      range.one? ? (range.begin + 1).to_s : "#{range.begin + 1},#{range.size}"
    end
  end
end
