# frozen_string_literal: true

require_relative 'registry'

module VCR
  class Cassette
    class Serializers < Registry
      KIND = 'serializer'
      BUILT_IN = { yaml: :YAML, syck: :Syck, psych: :Psych, json: :JSON, compressed: :Compressed }.freeze

      autoload :Compressed, 'fast_rspec/batteries/vcr/serializers/compressed'
      autoload :JSON,       'fast_rspec/batteries/vcr/serializers/json'
      autoload :Psych,      'fast_rspec/batteries/vcr/serializers/psych'
      autoload :Syck,       'fast_rspec/batteries/vcr/serializers/syck'
      autoload :YAML,       'fast_rspec/batteries/vcr/serializers/yaml'
    end

    # Adds what usually helps to an error the serializer's library raised.
    module ErrorHint
      private

      def hint(error, text)
        error.message << "\nNote: #{text}"
      rescue FrozenError
        error.define_singleton_method(:message) { "#{super()}\nNote: #{text}" }
      end
    end

    module EncodingErrorHandling
      include ErrorHint

      def handle_encoding_errors
        yield
      rescue *self::ENCODING_ERRORS => e
        hint(e, "Using VCR's `:preserve_exact_body_bytes` option may help prevent this error in the future.")
        raise
      end
    end

    module SyntaxErrorHandling
      include ErrorHint

      def handle_syntax_errors
        yield
      rescue *self::SYNTAX_ERRORS => e
        hint(e, 'This is a VCR cassette. If it is using ERB, you may have forgotten to pass the `:erb` ' \
                'option to `use_cassette`.')
        raise
      end
    end
  end
end
