# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # What the parent has to know to clean up after a worker that is killed: its prefix, and how to
      # connect to the servers it uses. Workers write that down in a pipe before their first key.
      class Belongings
        # A pipe does not mix up what is written by several at a time, up to this length.
        LIMIT = 4096

        def initialize
          @reader, @writer = IO.pipe(binmode: true)
          @read = []
        end

        # Where that fails (a certificate that cannot be written down, a pipe that is full, or closed by
        # a test), the keys of a killed worker are left to a run on another day.
        def add(prefix, client, options)
          line = "#{[Marshal.dump([Runner.worker_id, prefix, client, options])].pack('m0')}\n"
          @writer.write_nonblock(line, exception: false) if line.bytesize <= LIMIT
        rescue TypeError, IOError, SystemCallError
          nil
        end

        # Prefix, client and options for each server that a worker of this number has used.
        def take(id)
          text = @reader.read_nonblock(1 << 20, exception: false)
          @read.concat(text.lines.filter_map { |line| load(line) }) if text.is_a?(String)
          taken, @read = @read.partition { |worker, *| worker == id }
          taken.map { |_worker, *belonging| belonging }
        end

        private

        # nil for one that names a driver which only the worker has loaded.
        def load(line)
          Marshal.load(line.unpack1('m')) # rubocop:disable Security/MarshalLoad -- written by our workers
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
