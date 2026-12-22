# frozen_string_literal: true

module WebMock
  module Util
    # Failure messages put requests, stubs and matchers next to each other, whatever encodings they
    # are in. Everything becomes UTF-8, and bytes that are not are written out: "\\xFF".
    module Text
      BYTES = [Encoding::UTF_8, Encoding::US_ASCII, Encoding::BINARY].freeze

      module_function

      def utf8(value)
        text = value.to_s
        return text if text.encoding == Encoding::UTF_8 && text.valid_encoding?
        return text.encode(Encoding::UTF_8) if !BYTES.include?(text.encoding) && text.valid_encoding?

        escape(text)
      rescue EncodingError
        escape(text)
      end

      def escape(text)
        text.dup.force_encoding(Encoding::UTF_8).scrub { |bytes| bytes.unpack('C*').map { |byte| format('\x%02X', byte) }.join }
      end
      private_class_method :escape
    end
  end
end
