# frozen_string_literal: true

require 'json'
require 'yaml'

module WebMock
  module Util
    module Parsers
      # Real JSON goes to the JSON parser. Upstream reads bodies as YAML, so near-JSON (single
      # quotes, missing outer braces) matches there; it does here too, as a second attempt.
      class JSON
        QUOTED_OR_SEPARATOR = /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[:,]/m

        class << self
          def parse(json)
            ::JSON.parse(json)
          rescue ::JSON::ParserError, EncodingError
            parse_as_yaml(json)
          end

          # YAML wants a space after ":" and ",".
          def convert_json_to_yaml(json)
            json.gsub(QUOTED_OR_SEPARATOR) { |token| token.size == 1 ? "#{token} " : token.gsub('\/', '/') }
          end

          private

          def parse_as_yaml(json)
            yaml = convert_json_to_yaml(json)
            ::YAML.load(yaml)
          rescue ArgumentError, ::Psych::Exception => e
            raise ParseError, "Invalid JSON string: #{yaml}, Error: #{e.inspect}"
          end
        end
      end
    end
  end
end
