# frozen_string_literal: true

module VCR
  ResponseStatus = Struct.new(:code, :message) do
    def self.from_hash(hash) = new(hash['code'], hash['message'])

    def to_hash = { 'code' => code, 'message' => message }
  end

  class Response < Struct.new(:status, :headers, :body, :http_version, :adapter_metadata) # rubocop:disable Style/StructInheritance -- the modules' `initialize` calls the Struct's
    include Normalizers::Header
    include Normalizers::Body

    def self.from_hash(hash)
      new(ResponseStatus.from_hash(hash.fetch('status', {})), hash['headers'], body_from(hash['body']),
          hash['http_version'], hash['adapter_metadata'])
    end

    # Yields the plain body, unless the body is plain already.
    def self.decompress(body, type)
      require 'zlib'
      require 'stringio'
      case type
      when 'gzip' then yield Zlib::GzipReader.new(StringIO.new(body), encoding: 'ASCII-8BIT').read
      when 'deflate' then yield Zlib::Inflate.inflate(body)
      when 'identity', nil then nil
      else raise Errors::UnknownContentEncodingError, "unknown content encoding: #{type}"
      end
    end

    def initialize(*)
      super
      self.adapter_metadata ||= {}
    end

    def to_hash
      hash = { 'status' => status.to_hash, 'headers' => headers, 'body' => serializable_body }
      hash['http_version'] = http_version if http_version
      hash['adapter_metadata'] = adapter_metadata unless adapter_metadata.empty?
      hash
    end

    def update_content_length_header
      edit_header('Content-Length') { body ? body.bytesize.to_s : '0' }
    end

    def content_encoding = get_header('Content-Encoding')&.first

    # The answer to HEAD names an encoding for a body that it does not have.
    def compressed? = !body.to_s.empty? && %w[gzip deflate].include?(content_encoding)

    def vcr_decompressed? = adapter_metadata['vcr_decompressed']

    # Replaces the body and remembers how it was compressed, for `recompress` on playback.
    def decompress
      return self if body.to_s.empty?

      type = content_encoding
      self.class.decompress(body, type) do |plain|
        self.body = plain
        update_content_length_header
        adapter_metadata['vcr_decompressed'] = type
        delete_header('Content-Encoding')
      end
      self
    end

    def recompress
      type = vcr_decompressed?
      compressed = self.class.compress(body, type) or return

      self.body = compressed
      update_content_length_header
      headers['Content-Encoding'] = type
    end

    def self.compress(body, type)
      require 'zlib'
      case type
      when 'gzip' then Zlib.gzip(body)
      when 'deflate' then Zlib::Deflate.deflate(body)
      when 'identity', nil then nil
      else raise Errors::UnknownContentEncodingError, "unknown content encoding: #{type}"
      end
    end
  end
end
