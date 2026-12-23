# frozen_string_literal: true

require 'json'

module WebMock
  module Util
    module Parsers
      # Reads a body as the server at the other end would: strictly, and as UTF-8.
      class JSON
        ERROR_PREFIX = 'Invalid JSON string: '
        MAX_NESTING = 1000
        BYTES = [Encoding::BINARY, Encoding::US_ASCII].freeze

        class << self
          def parse(json)
            ::JSON.parse(text(json), max_nesting: MAX_NESTING, allow_duplicate_key: true)
          rescue ::JSON::ParserError, EncodingError => e
            raise ParseError, "#{ERROR_PREFIX}#{e.message}"
          end

          # The body in UTF-8, without a byte order mark.
          def text(json)
            json = BYTES.include?(json.encoding) ? json.dup.force_encoding(Encoding::UTF_8) : json.encode(Encoding::UTF_8)
            raise ParseError, "#{ERROR_PREFIX}not valid UTF-8" unless json.valid_encoding?

            json.delete_prefix("\uFEFF")
          end
        end
      end
    end
  end
end
