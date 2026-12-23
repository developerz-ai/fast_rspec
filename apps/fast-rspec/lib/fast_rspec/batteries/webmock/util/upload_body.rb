# frozen_string_literal: true

module WebMock
  module Util
    # Reads what a client is about to upload, for matching and recording.
    module UploadBody
      CHUNK = 16_384
      PUSHED_BACK_AT_MOST = 8192 # the size of Ruby's read buffer
      KERNEL_METHOD = Kernel.instance_method(:method)
      private_constant :KERNEL_METHOD

      module_function

      # All of it, from a stream that need not support more than Net::HTTP uses of it:
      # `read(length)`, or `read(length, buffer)`.
      def read(stream)
        required = required_arguments(stream)
        return stream.read if required.zero?

        body = +''.b
        while (chunk = next_chunk(stream, required)) && !chunk.empty?
          body << chunk.b
        end
        body
      end

      # Whether what is read can be put back. `raw:` for a client that reads by length, which gives
      # bytes whatever the encodings of a file are.
      def rewindable?(stream, raw: false)
        return true if stream.instance_of?(StringIO) || gzip?(stream)
        return false unless stream.is_a?(File) || stream.class.name == 'Tempfile' # rubocop:disable Style/ClassEqualityComparison -- naming it loads the file

        stream.stat.file? && (raw || stream.internal_encoding.nil?)
      end

      # The bytes that a client reading by length will send of a file or stream, nil if reading them
      # now would take them from it.
      def sent(body, headers)
        return unless body.respond_to?(:read) && rewindable?(body, raw: true)

        _name, length = headers.find { |name, _| name.to_s.casecmp?('content-length') }
        peek(body, raw: true, limit: length && [length.to_i, 0].max).force_encoding(Encoding::BINARY)
      end

      # The rest of a rewindable stream, which is then where it was: the client reads it after us. With
      # `raw: true` there may be a limit, in bytes, as a file can be larger than the memory.
      def peek(stream, raw: false, limit: nil)
        return peek_string(stream, limit) if stream.instance_of?(StringIO)
        return stream.read(limit).to_s.tap { |rest| stream.ungetc(rest) } if gzip?(stream)

        file = stream.to_io
        # Before anything asks for the position, which drops pushed back bytes.
        rest = raw ? read_bytes(file, limit) : file.read
        put_back(file, rest.b)
        limit ? rest.byteslice(0, limit) : rest
      end

      def gzip?(stream) = defined?(::Zlib::GzipReader) && stream.instance_of?(::Zlib::GzipReader)
      private_class_method :gzip?

      # Never less than what may have been pushed back, as `put_back` has to know all of that.
      def read_bytes(file, limit)
        wanted = limit ? [limit, PUSHED_BACK_AT_MOST].max : Float::INFINITY
        bytes = +''.b
        while bytes.bytesize < wanted && (chunk = file.read([CHUNK, wanted - bytes.bytesize].min))
          bytes << chunk
        end
        bytes
      end
      private_class_method :read_bytes

      def peek_string(stream, limit)
        position = stream.pos
        stream.read(limit).to_s
      ensure
        stream.pos = position
      end
      private_class_method :peek_string

      # By seeking, and pushing back again what an earlier `ungetbyte` had put in front.
      def put_back(file, rest)
        start = [file.pos - rest.bytesize, 0].max
        extra = rest.bytesize - (file.pos - start)
        file.seek(start)
        known = rest.byteslice(extra..)
        changed = last_difference(file.read([PUSHED_BACK_AT_MOST, known.bytesize].min).to_s, known)
        file.seek(start + changed)
        file.ungetbyte(rest.byteslice(0, extra + changed)) if (extra + changed).positive?
      end
      private_class_method :put_back

      # How many bytes from the start are not all the same in both.
      def last_difference(on_disk, wanted)
        on_disk.bytesize.downto(1).find { |size| on_disk.getbyte(size - 1) != wanted.getbyte(size - 1) } || 0
      end
      private_class_method :last_difference

      def required_arguments(stream)
        arity = KERNEL_METHOD.bind_call(stream, :read).arity
        arity.negative? ? -arity - 1 : arity
      rescue NameError # answered by method_missing
        0
      end
      private_class_method :required_arguments

      def next_chunk(stream, required)
        required > 1 ? stream.read(CHUNK, +'') : stream.read(CHUNK)
      rescue EOFError
        nil
      end
      private_class_method :next_chunk
    end
  end
end
