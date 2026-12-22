# frozen_string_literal: true

require 'zlib'

module VCR
  class Cassette
    class Serializers
      # The YAML serializer's output, deflated.
      module Compressed
        module_function

        def file_extension = 'zz'

        def serialize(hash) = Zlib::Deflate.deflate(YAML.serialize(hash))

        def deserialize(string) = YAML.deserialize(Zlib::Inflate.inflate(string))
      end
    end
  end
end
