# frozen_string_literal: true

module FastRspec
  module Isolation
    # What the parent has to know to clean up after a worker that is killed, and only the worker can
    # tell: servers it uses, directories it has made. Workers write that down in a pipe beforehand.
    class Belongings
      # A pipe does not mix up what is written by several at a time, up to this length.
      LIMIT = 4096

      # `left` says what becomes of things that are not written down.
      def initialize(left)
        @left = left
        @reader, @writer = IO.pipe(binmode: true)
        @read = []
        @incomplete, @failed = IO.pipe # the numbers of workers that could not write something down
        @unwritten = []
      end

      # A pipe is no file that a password for Redis could be found in. On Linux it holds some 400
      # directories or 170 connections, and is emptied for each worker that is lost.
      def add(*belonging)
        @failed.write_nonblock("#{Runner.worker_id}\n", exception: false) unless written?(belonging)
      rescue IOError, SystemCallError
        nil # a test has closed our pipes
      end

      # What workers of this number have added, each as it was given.
      def take(id)
        @read.concat(lines(@reader).filter_map { |line| load(line) })
        @unwritten.concat(lines(@incomplete).map(&:to_i))
        Runner.interject("worker #{id} died, and not all it used had been noted: #{@left}") if @unwritten.delete(id)
        taken, @read = @read.partition { |worker, *| worker == id }
        taken.map { |_worker, *belonging| belonging }
      end

      private

      def written?(belonging)
        line = "#{[Marshal.dump([Runner.worker_id, *belonging])].pack('m0')}\n"
        line.bytesize <= LIMIT && @writer.write_nonblock(line, exception: false) != :wait_writable
      rescue TypeError
        false # a certificate, say
      end

      def lines(pipe)
        text = pipe.read_nonblock(1 << 20, exception: false)
        text.is_a?(String) ? text.lines : []
      end

      # nil for what names a class that only the worker has loaded.
      def load(line)
        Marshal.load(line.unpack1('m')) # rubocop:disable Security/MarshalLoad -- written by our workers
      rescue ArgumentError
        nil
      end
    end
  end
end
