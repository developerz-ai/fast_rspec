# frozen_string_literal: true

module VCR
  # What requests and responses have in common. Strings are copied to plain ones on the way in:
  # subclasses and instance variables would end up in the YAML.
  module Normalizers
    module Body
      module ClassMethods
        # A cassette's body: a string in old ones, a hash with its encoding in newer ones.
        def body_from(hash_or_string)
          return hash_or_string unless hash_or_string.is_a?(Hash)

          string, base64, encoding = hash_or_string.values_at('string', 'base64_string', 'encoding')
          return try_encode_string(string, encoding) unless base64

          force_encode_string(base64.unpack1('m'), encoding)
        end

        def force_encode_string(string, encoding) = encoding ? string.force_encoding(encoding) : string

        def try_encode_string(string, encoding_name)
          return string if encoding_name.nil? || string.nil?

          encoding = Encoding.find(encoding_name)
          return string if string.encoding == encoding
          return string.force_encoding(encoding) if encoding == Encoding::BINARY

          string.encode(encoding)
        rescue EncodingError => e
          warn "VCR: got `#{e.class.name}: #{e.message}` while trying to encode the #{string.encoding.name} " \
               "#{name.split('::').last.downcase} body to the original body encoding (#{encoding}). Consider " \
               'using the `:preserve_exact_body_bytes` option to work around this.'
          string
        end
      end

      def self.included(klass)
        super
        klass.extend(ClassMethods)
      end

      def initialize(*)
        super
        unless body.nil? || body.is_a?(String)
          raise ArgumentError, "#{self.class} initialized with an invalid (non-String) body of class " \
                               "#{body.class}: #{body.inspect}."
        end

        self.body = String.new(body.to_s)
      end

      private

      def serializable_body
        text = String.new(body.to_s)
        exact = VCR.configuration.preserve_exact_body_bytes_for?(self)
        content = exact ? { 'base64_string' => [text].pack('m') } : { 'string' => text }
        { 'encoding' => text.encoding.name }.merge(content)
      end
    end

    module Header
      def initialize(*)
        super
        self.headers = (headers || {}).to_h do |name, value|
          [String.new(name), plain_strings(value.is_a?(Array) ? value : [value].compact)]
        end
      end

      private

      def plain_strings(values)
        values.map do |value|
          case value
          when String then String.new(value)
          when Array then plain_strings(value)
          else value
          end
        end
      end

      # The name as the headers spell it.
      def header_key(name) = headers.each_key.find { |key| key.casecmp?(name) }

      def get_header(name)
        key = header_key(name)
        headers[key] if key
      end

      def edit_header(name, value = nil)
        key = header_key(name) or return
        headers[key] = Array(value || yield(headers[key]))
      end

      def delete_header(name) = headers.delete(header_key(name))
    end
  end
end
