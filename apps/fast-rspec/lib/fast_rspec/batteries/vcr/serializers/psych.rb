# frozen_string_literal: true

require 'psych'

module VCR
  class Cassette
    class Serializers
      module Psych
        extend EncodingErrorHandling
        extend SyntaxErrorHandling

        ENCODING_ERRORS = [ArgumentError].freeze
        SYNTAX_ERRORS = [::Psych::SyntaxError].freeze

        module_function

        def file_extension = 'yml'

        def serialize(hash) = handle_encoding_errors { ::Psych.dump(hash).gsub(": \n", ": null\n") }

        def deserialize(string) = handle_encoding_errors { handle_syntax_errors { ::Psych.load(string) } }
      end
    end
  end
end
