# frozen_string_literal: true

require 'yaml'

module VCR
  class Cassette
    class Serializers
      module YAML
        extend EncodingErrorHandling
        extend SyntaxErrorHandling

        ENCODING_ERRORS = [ArgumentError].freeze
        SYNTAX_ERRORS = [::Psych::SyntaxError].freeze

        module_function

        def file_extension = 'yml'

        # Psych writes nil as nothing, which leaves a trailing space for editors to strip.
        def serialize(hash) = handle_encoding_errors { ::YAML.dump(hash).gsub(": \n", ": null\n") }

        # Cassettes are the user's own files, and old ones hold more than plain types.
        def deserialize(string)
          handle_encoding_errors { handle_syntax_errors { ::YAML.unsafe_load(string) } }
        end
      end
    end
  end
end
