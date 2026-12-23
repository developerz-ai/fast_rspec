# frozen_string_literal: true

module FastRspec
  module Isolation
    # What the parent has to know to clean up after a worker that is killed, and only the worker can
    # tell: servers it uses, directories it has made. Workers write that down in a pipe beforehand.
    class Belongings
      # A pipe does not mix up what is written by several at a time, up to this length.
      LIMIT = 4096

      def initialize
        @reader, @writer = IO.pipe(binmode: true)
        @read = []
      end

      # Where that fails (a certificate that cannot be written down, a pipe that is full, or closed by
      # a test), what belongs to a killed worker stays. On Linux the pipe holds some 400 directories or
      # 170 connections, and is emptied for each worker that is lost.
      def add(*belonging)
        line = "#{[Marshal.dump([Runner.worker_id, *belonging])].pack('m0')}\n"
        @writer.write_nonblock(line, exception: false) if line.bytesize <= LIMIT
      rescue TypeError, IOError, SystemCallError
        nil
      end

      # What workers of this number have added, each as it was given.
      def take(id)
        text = @reader.read_nonblock(1 << 20, exception: false)
        @read.concat(text.lines.filter_map { |line| load(line) }) if text.is_a?(String)
        taken, @read = @read.partition { |worker, *| worker == id }
        taken.map { |_worker, *belonging| belonging }
      end

      private

      # nil for what names a class that only the worker has loaded.
      def load(line)
        Marshal.load(line.unpack1('m')) # rubocop:disable Security/MarshalLoad -- written by our workers
      rescue ArgumentError
        nil
      end
    end
  end
end
