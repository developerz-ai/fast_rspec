# frozen_string_literal: true

module WebMock
  module Util
    # Headers compare by normalized name, so `:content_type`, "content-type" and "Content-Type"
    # are one header; "content_type" is another, as it is to a server. Repeated values are sorted
    # because their order is not significant here.
    class Headers
      JOIN = ', '
      ORDERED = %w[Set-Cookie Transfer-Encoding].freeze

      class << self
        def normalize_headers(headers)
          return unless headers

          headers.each_with_object({}) do |(name, value), normalized|
            normalized[normalize_name(name)] = normalize_value(value)
          end
        end

        # A client applies cookies and undoes encodings in the order the server sent them.
        def normalize_response_headers(headers)
          normalized = normalize_headers(headers)
          headers&.each do |name, values|
            name = normalize_name(name)
            next unless ORDERED.include?(name) && normalized.key?(name) && values.is_a?(Array)

            normalized[name] = values.one? ? values.first.to_s : values.map(&:to_s)
          end
          normalized
        end

        def normalize_name(name)
          name = name.is_a?(Symbol) ? name.to_s.tr('_', '-') : name.to_s
          name.gsub(/[^-_]+/, &:capitalize)
        end

        def sorted_headers_string(headers) = "{#{pairs(headers).join(', ')}}"

        def pp_headers_string(headers) = "{\n\t  #{pairs(headers).join(",\n\t  ")}\n    }"

        def basic_auth_header(*credentials) = "Basic #{[credentials.join(':')].pack('m0')}"

        def decode_userinfo_from_header(header) = header.delete_prefix('Basic ').unpack1('m')

        private

        def normalize_value(value)
          case value
          when Regexp then value
          when Array then value.size == 1 ? value.first.to_s : value.map(&:to_s).sort
          else value.to_s
          end
        end

        def pairs(headers)
          normalize_headers(headers).map do |name, value|
            "'#{Text.utf8(name)}'=>#{Text.utf8(inspect_value(value))}"
          end.sort
        end

        def inspect_value(value)
          case value
          when Regexp then value.inspect
          when Array then "[#{value.map { |element| "'#{Text.utf8(element)}'" }.join(', ')}]"
          else "'#{Text.utf8(value)}'"
          end
        end
      end
    end
  end
end
