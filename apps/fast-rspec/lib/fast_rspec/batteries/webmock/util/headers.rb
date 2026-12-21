# frozen_string_literal: true

module WebMock
  module Util
    # Headers compare by normalized name, so `:content_type`, "content-type" and "Content-Type"
    # are one header. Repeated values are sorted because their order is not significant here.
    class Headers
      JOIN = ', '

      class << self
        def normalize_headers(headers)
          return unless headers

          headers.each_with_object({}) do |(name, value), normalized|
            normalized[normalize_name(name)] = normalize_value(value)
          end
        end

        def normalize_name(name) = name.to_s.tr('_', '-').split('-').map!(&:capitalize).join('-')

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
          normalize_headers(headers).map { |name, value| "'#{name}'=>#{inspect_value(value)}" }.sort
        end

        def inspect_value(value)
          case value
          when Regexp then value.inspect
          when Array then "[#{value.map { |element| "'#{element}'" }.join(', ')}]"
          else "'#{value}'"
          end
        end
      end
    end
  end
end
