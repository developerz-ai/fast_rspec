# frozen_string_literal: true

require 'json'

module VCR
  class Cassette
    class Serializers
      module JSON
        extend EncodingErrorHandling
        extend SyntaxErrorHandling

        ENCODING_ERRORS = [ArgumentError, ::JSON::GeneratorError].freeze
        SYNTAX_ERRORS = [::JSON::ParserError].freeze

        module_function

        def file_extension = 'json'

        def serialize(hash) = handle_encoding_errors { ::JSON.pretty_generate(hash) }

        def deserialize(string) = handle_encoding_errors { handle_syntax_errors { ::JSON.parse(string) } }
      end
    end
  end
end
