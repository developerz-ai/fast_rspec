# frozen_string_literal: true

require 'io/wait'

module FastRspec
  module Runner
    # Frames over a stream socket. The parent sends unit indexes (cheap, fixed size); workers send
    # Marshal-ed messages, one per unit, each after its length.
    class Wire
      # The other end is gone. Not an EPIPE, which a test can raise about a pipe of its own.
      class Closed < Error; end

      # This end is gone: there are tests that close every file they can find.
      class Broken < Error; end

      # In place of an index. A SIGINT comes with INTERRUPT or LEAVE. PARK ends assignments;
      # SHUTDOWN lets a parked process run its teardown and exit handlers.
      STOP = 0xFFFFFFFF
      INTERRUPT = STOP - 1
      LEAVE = STOP - 2
      PARK = STOP - 3
      SHUTDOWN = STOP - 4
      WORDS = SHUTDOWN..STOP

      # Seconds from one look for a word to the next.
      INTERVAL = 0.005

      # Seconds without the rest of a message until we ask whether its sender is still there.
      PATIENCE = 0.5

      INDEX = 4
      READ_AHEAD = 65_536
      LENGTH = 8

      attr_reader :io

      def initialize(io)
        @io = io
        @inode = io.stat.ino
        io.binmode
        io.sync = true
      end

      def send_indexes(indexes) = write(indexes.pack('N*'))

      # For a signal handler, which may have interrupted the above. IO#write would not have it: it holds a lock.
      def send_word(word)
        @io.send([word].pack('N'), 0)
      rescue IOError, Errno::EBADF, Errno::EPIPE, Errno::ECONNRESET
        raise Closed
      end

      # LEAVE stays on the wire, for whoever looks for it later: a signal that comes while something is read has Ruby
      # raise, and what was read is lost.
      def read_index
        index = receive(Socket::MSG_WAITALL | Socket::MSG_PEEK)
        index == LEAVE ? index : receive(Socket::MSG_WAITALL)
      rescue Errno::ECONNRESET
        nil
      rescue IOError, Errno::EBADF
        raise Broken
      end

      # Discard any assignments that were cut short. A LEAVE is not a teardown grant, but
      # remember it for the worker's signal handler after consuming it.
      def shutdown_granted?
        while (bytes = @io.read(INDEX))&.bytesize == INDEX
          index = bytes.unpack1('N')
          return true if index == SHUTDOWN

          @told_to_leave = true if index == LEAVE
        end
        true # EOF: the parent can no longer grant teardown, so clean up without it.
      rescue Errno::ECONNRESET
        true
      rescue IOError, Errno::EBADF
        raise Broken
      end

      # The last thing that waits to be read, if that is one of these words within so many seconds. For a signal
      # handler, so it changes nothing, and goes by nothing that the test it interrupts may have changed.
      def word(patience, words = WORDS)
        deadline = Clock.now + patience
        until words.cover?(last = waiting.last)
          return if Clock.now > deadline

          Clock.sleep(INTERVAL)
        end
        last
      end

      # The parent says nothing after LEAVE, but maybe something else before it.
      def told_to_leave?(patience) = @told_to_leave || word(patience, LEAVE..LEAVE) == LEAVE

      def send_message(message) = send_encoded(encode(message))

      # Apart from sending because it runs user code (`marshal_dump`), which may raise anything.
      def encode(message) = Marshal.dump(message)

      def send_encoded(body) = write([body.bytesize].pack('Q>'), body)

      # nil when the peer is gone, whether between frames or in the middle of one. The block, if any, says whether it
      # has ended. nil as well once a signal that had Ruby raise has cut this short: nobody knows then where the next
      # frame begins.
      def read_message(bounded: false, &)
        return if @reading

        @reading = true
        header = bounded ? read_body(LENGTH, &) : @io.read(LENGTH)
        body = read_body(header.unpack1('Q>'), &) if header&.bytesize == LENGTH
        @reading = false
        decode(body) if body
      rescue Errno::ECONNRESET
        nil
      end

      def close = (@io.close unless @io.closed?)

      private

      # A process that a test has forked keeps the socket open. If the worker was killed before it had sent all of this,
      # the rest never comes, and neither does an end.
      def read_body(size)
        body = String.new(capacity: size)
        while body.bytesize < size
          part = @io.read_nonblock(size - body.bytesize, exception: false)
          return if part.nil?
          next body << part unless part == :wait_readable
          # What it did send is there once it has ended.
          return if !@io.wait_readable(PATIENCE) && block_given? && yield && !@io.wait_readable(0)
        end
        body
      end

      # Not through the buffer of the IO, or `word` would not see what is in there.
      def receive(flags) = @io.recv(INDEX, flags)&.unpack1('N')

      # Into the same string each time: a new one of that size takes ten times as long. At the end of the wire the
      # parent is gone. It may not even have known of this worker, if a signal ended it just after the fork.
      def waiting
        bytes = @io.recv_nonblock(READ_AHEAD, Socket::MSG_PEEK, @ahead ||= +'', exception: false)
        return [] if bytes == :wait_readable

        bytes.to_s.empty? ? [LEAVE] : bytes.unpack('N*')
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

      # A test that has closed every file may have opened others since, one of them under our number. That one is not
      # ours to write to.
      def write(*)
        raise Broken unless @io.stat.ino == @inode

        @io.write(*)
      rescue Errno::EPIPE
        raise Closed
      rescue IOError, Errno::EBADF
        raise Broken
      end
    end
  end
end
