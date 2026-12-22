# frozen_string_literal: true

module WebMock
  module Util
    # Percent-encoding as RFC 3986 defines it. Everything works on bytes: request URIs are not
    # always valid UTF-8.
    module Percent
      UNSAFE = /[^a-zA-Z0-9\-._~]/n
      UNSAFE_OR_PERCENT = /[^a-zA-Z0-9\-._~%]/n
      ENCODED = Array.new(256) { |byte| format('%%%02X', byte).freeze }.freeze

      module_function

      def encode(text, unsafe = UNSAFE)
        text.to_s.b.gsub(unsafe) { |char| ENCODED[char.ord] }.force_encoding(Encoding::UTF_8)
      end

      def decode(text)
        return text.dup.force_encoding(Encoding::UTF_8) unless text.include?('%')

        text.b.gsub(/%(\h\h)/n) { ::Regexp.last_match(1).hex.chr }.force_encoding(Encoding::UTF_8)
      end

      # The one spelling all equivalent spellings share: characters that need no encoding are
      # decoded, the rest are encoded, and `keep` lists those whose encoded form means something
      # else than the bare character.
      def normalize(text, unsafe, keep = '%')
        bytes = text.b
        return text.dup.force_encoding(Encoding::UTF_8) unless bytes.include?('%') || bytes.match?(unsafe)

        decoded = bytes.gsub(/%(\h\h)?/n) do
          char = ::Regexp.last_match(1) ? ::Regexp.last_match(1).hex.chr : '%'
          keep.include?(char) ? ENCODED[char.ord] : char
        end
        compose(decoded).gsub(unsafe) { |char| ENCODED[char.ord] }.force_encoding(Encoding::UTF_8)
      end

      # "é" typed as one code point or as "e" plus an accent is the same path.
      def compose(bytes)
        return bytes if bytes.ascii_only?

        text = bytes.dup.force_encoding(Encoding::UTF_8)
        text.valid_encoding? ? text.unicode_normalize(:nfc).b : bytes
      end
      private_class_method :compose
    end
  end
end
