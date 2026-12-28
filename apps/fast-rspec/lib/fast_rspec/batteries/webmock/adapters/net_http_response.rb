# frozen_string_literal: true

module Net
  # The body of a response to a stub has been read by the time the caller gets it, and
  # Net::HTTPResponse refuses to stream a body twice. Unless the caller read it before, this lets
  # one `read_body` with a block or destination work as if it had not been.
  module WebMockHTTPResponse
    attr_writer :webmock_body_unread

    def read? = @read ? true : false

    # Assigned before anything was read, it takes the place of what was to come.
    def body=(value)
      super
      @read = @webmock_body_unread = true
    end

    def read_body(dest = nil, &block)
      return super unless @read && @webmock_body_unread

      @webmock_body_unread = false
      raise ArgumentError, 'both arg and block given for HTTP method' if dest && block
      return @body if @body.nil? || (dest.nil? && block.nil?)

      dest ||= ::Net::ReadAdapter.new(block)
      dest << @body.dup
      @body = dest
    end
    READ_BODY = instance_method(:read_body)

    # As Net::HTTP does it, but that it asks for the rest at the end by `read_body`, which a test may have replaced.
    def reading_body(socket, allowed)
      @socket = socket
      @body_exist = allowed && self.class.body_permitted?
      yield
      READ_BODY.bind_call(self)
    ensure
      @socket = nil
    end

    private

    # Net::HTTP collects the body in this, if the caller has nothing to put it in.
    def procdest(dest, block)
      dest || block || !(::WebMock::NetHTTPBody === @socket) ? super : @socket.empty_string
    end
  end
end

module WebMock # rubocop:disable Style/OneClassPerFile -- both only make sense together
  # Where Net::HTTPResponse reads a body from when none comes over a connection. Being read like a
  # real one, it is decoded, streamed and given its encoding like a real one.
  class NetHTTPBody
    # `pieces` are what a block given to `read_body` gets, one by one.
    def initialize(response, pieces)
      @response = response
      @encoding = (pieces.first || ''.b).encoding
      @encoded = !response['content-encoding'].nil?
      # Read as it is, an empty body comes as an empty string. Among chunks it would be the end.
      @pieces = @encoded || response.chunked? ? pieces.reject(&:empty?) : pieces.dup
      @chunk = nil
      @spent = false
    end

    def closed? = false

    # An empty string takes on the encoding of what is appended only if that is not all ASCII.
    # A stub's body is to have its own in any case, unless it comes out of a decoder.
    def empty_string = @encoded ? +'' : String.new(encoding: @encoding)

    def read_all(dest = +'')
      raise EOFError, 'end of file reached' if @spent

      @spent = true
      return dest.replace(bytes(@pieces.shift)) if whole?(dest) # which shares a large body instead of copying it

      dest << bytes(@pieces.shift) until @pieces.empty?
      dest
    end

    # A stub's Content-Length need not be right. It counts only for a body that gets decoded, where
    # it decides what is an error.
    def read(length, dest = +'', _ignore_eof = false) # rubocop:disable Style/OptionalBooleanParameter -- Net::BufferedIO's signature
      return read_chunk(dest) if @chunk

      @pieces = first_bytes(length) if @encoded && @response['content-encoding'].nil?
      read_all(dest)
    end

    # The chunked encoding, for a stub with that Transfer-Encoding: a line with the size, the
    # chunk, two bytes to end it; an empty line after the last.
    def readuntil(*, **)
      line = "#{readline}\r\n"
      @spent = true if @pieces.empty? && @chunk.nil?
      line
    end

    def readline
      @chunk = [@pieces.shift, "\r\n"] unless @pieces.empty?
      return @chunk.first.bytesize.to_s(16) if @chunk
      return '' if @ended

      @ended = true
      '0'
    end

    private

    # Whether the one piece there is can be the string to read into.
    def whole?(dest)
      @pieces.one? && dest.instance_of?(String) && dest.empty? && dest.encoding == @pieces.first.encoding
    end

    def read_chunk(dest)
      dest << bytes(@chunk.shift)
      @chunk = nil if @chunk.empty?
      dest
    end

    def first_bytes(length)
      @pieces.filter_map do |piece|
        piece = piece.byteslice(0, length)
        length -= piece.bytesize
        piece unless piece.empty?
      end
    end

    # The caller's own, to change as it likes. To detect the encoding Net::HTTP looks at the bytes.
    def bytes(piece)
      encoding = @response.instance_variable_get(:@body_encoding)
      encoding.nil? || encoding == false || encoding.is_a?(Encoding) ? piece.dup : piece.b
    end
  end
end
