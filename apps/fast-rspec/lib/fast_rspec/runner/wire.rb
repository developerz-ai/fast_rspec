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

      def send_message(message)
        body = Marshal.dump(message)
        write([body.bytesize].pack('N'), body)
      end

      # nil when the peer is gone, whether between frames or in the middle of one.
      def read_message
        header = @io.read(HEADER)
        return unless header&.bytesize == HEADER

        size = header.unpack1('N')
        body = @io.read(size)
        # The peer is our own worker process, not an untrusted source.
        Marshal.load(body) if body&.bytesize == size # rubocop:disable Security/MarshalLoad
      rescue Errno::ECONNRESET
        nil
      end

      def close = @io.close

      private

      def write(*)
        @io.write(*)
      rescue Errno::EPIPE
        raise Closed
      end
    end
  end
end
