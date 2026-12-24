# frozen_string_literal: true

module RSpec
  module Support
    # A string held in one encoding: whatever is added is transcoded, and what cannot be is
    # shown as `?` instead of raising while a failure is being reported.
    class EncodedString
      UTF_8 = 'UTF-8'
      US_ASCII = 'US-ASCII'
      REPLACE = '?'

      def self.pick_encoding(source_a, source_b)
        Encoding.compatible?(source_a, source_b) || Encoding.default_external
      end

      attr_reader :source_encoding

      def initialize(string, encoding = nil)
        @encoding = encoding
        @source_encoding = string.encoding
        @string = convert(string)
      end

      def <<(string)
        @string << convert(string)
      end

      def split(separator)
        @string.split(convert(separator))
      end

      def to_s = @string
      alias to_str to_s

      def lines(...) = @string.lines(...)
      def encoding = @string.encoding
      def empty? = @string.empty?
      def ==(other) = @string == other
      def eql?(other) = @string.eql?(other)
      def hash = @string.hash

      private

      # `scrub` wants its argument in an encoding that goes with the string's, unless Ruby knows already that the
      # string is valid. It does where the string was made, but not in another process that it was sent to.
      def convert(string)
        clean = string.valid_encoding? ? string : string.scrub(REPLACE.encode(string.encoding))
        clean.encode(@encoding, invalid: :replace, undef: :replace, replace: REPLACE)
      rescue Encoding::ConverterNotFoundError
        clean.dup.force_encoding(@encoding).scrub(REPLACE)
      end
    end
  end
end
