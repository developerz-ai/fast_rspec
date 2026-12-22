# frozen_string_literal: true

require 'yaml'

module VCR
  class Cassette
    class Serializers
      # Ruby has had no Syck since 2.0; the name still works, on Psych.
      module Syck
        extend EncodingErrorHandling
        extend SyntaxErrorHandling

        ENCODING_ERRORS = [ArgumentError].freeze
        SYNTAX_ERRORS = [::Psych::SyntaxError].freeze

        module_function

        def file_extension = 'yml'

        def serialize(hash) = handle_encoding_errors { ::YAML.dump(hash) }

        def deserialize(string) = handle_encoding_errors { handle_syntax_errors { ::YAML.load(string) } }
      end
    end
  end
end
