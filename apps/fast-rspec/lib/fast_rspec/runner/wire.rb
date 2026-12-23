# frozen_string_literal: true

module FastRspec
  module Runner
    # Frames over a stream socket. The parent sends unit indexes (cheap, fixed size); workers send
    # Marshal-ed messages, one per unit, each after its length.
    class Wire
      # The other end is gone. Not an EPIPE, which a test can raise about a pipe of its own.
      class Closed < Error; end

      # This end is gone: there are tests that close every file they can find.
      class Broken < Error; end

      # In place of an index. A SIGINT comes with the last two: the user has interrupted the run, and leave
      # at once, whatever is running.
      STOP = 0xFFFFFFFF
      INTERRUPT = STOP - 1
      LEAVE = STOP - 2
      WORDS = LEAVE..STOP

      # Seconds from one look for a word to the next.
      INTERVAL = 0.005

      INDEX = 4
      READ_AHEAD = 65_536
      LENGTH = 8

      attr_reader :io

      def initialize(io)
        @io = io
        io.binmode
        io.sync = true
      end

      def send_indexes(indexes) = write(indexes.pack('N*'))

      # For a signal handler, which may have interrupted the above. IO#write would not have it: it holds a lock.
      def send_word(word)
        @io.send([word].pack('N'), 0)
      rescue Errno::EPIPE, Errno::ECONNRESET
        raise Closed
      end

      # Not through the buffer of the IO, or `word` would not see what is in there.
      def read_index
        @io.recv(INDEX, Socket::MSG_WAITALL)&.unpack1('N')
      rescue IOError, Errno::EBADF
        raise Broken
      end

      # The last of the WORDS that wait to be read, if one does within so many seconds. For a signal
      # handler, so it changes nothing.
      def word(patience)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + patience
        until WORDS.cover?(last = waiting.last)
          return if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

          sleep INTERVAL
        end
        last
      end

      def send_message(message) = send_encoded(encode(message))

      # Apart from sending because it runs user code (`marshal_dump`), which may raise anything.
      def encode(message) = Marshal.dump(message)

      def send_encoded(body) = write([body.bytesize].pack('Q>'), body)

      # nil when the peer is gone, whether between frames or in the middle of one.
      def read_message
        header = @io.read(LENGTH)
        return unless header&.bytesize == LENGTH

        size = header.unpack1('Q>')
        body = @io.read(size)
        decode(body) if body&.bytesize == size
      rescue Errno::ECONNRESET
        nil
      end

      def close = @io.close

      private

      # Into the same string each time: a new one of that size takes ten times as long.
      def waiting
        bytes = @io.recv_nonblock(READ_AHEAD, Socket::MSG_PEEK, @ahead ||= +'', exception: false)
        bytes.is_a?(String) ? bytes.unpack('N*') : []
      rescue IOError, SystemCallError
        []
      end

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
      rescue IOError, Errno::EBADF
        raise Broken
      end
    end
  end
end
