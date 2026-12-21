# frozen_string_literal: true

module FastRspec
  module Runner
    # Length-prefixed frames over a stream socket. The parent sends unit indexes (cheap,
    # fixed size); workers send Marshal-ed messages, one per unit.
    class Wire
      # The other end is gone. Not an EPIPE, which a test can raise about a pipe of its own.
      class Closed < Error; end

      STOP = 0xFFFFFFFF
      HEADER = 4

      attr_reader :io

      def initialize(io)
        @io = io
        io.binmode
        io.sync = true
      end

      def send_index(index) = write([index].pack('N'))

      def read_index = @io.read(HEADER)&.unpack1('N')

      def send_message(message) = send_encoded(encode(message))

      # Apart from sending because it runs user code (`marshal_dump`), which may raise anything.
      def encode(message) = Marshal.dump(message)

      def send_encoded(body) = write([body.bytesize].pack('N'), body)

      # nil when the peer is gone, whether between frames or in the middle of one.
      def read_message
        header = @io.read(HEADER)
        return unless header&.bytesize == HEADER

        size = header.unpack1('N')
        body = @io.read(size)
        decode(body) if body&.bytesize == size
      rescue Errno::ECONNRESET
        nil
      end

      def close = @io.close

      private

      # The peer is our own worker process, not an untrusted source. It may know classes the
      # parent does not: a test can define one.
      def decode(body)
        Marshal.load(body) # rubocop:disable Security/MarshalLoad
      rescue StandardError, ScriptError, SystemExit => e # user code may do anything but interrupt us
        [:lost, "result could not be read by the parent process: #{e.message}"]
      end

      def write(*)
        @io.write(*)
      rescue Errno::EPIPE
        raise Closed
      end
    end
  end
end
