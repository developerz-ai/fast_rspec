# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # For the Ractors that a test starts. They cannot reach the Worker, which has locks and connections. So each
      # makes one for itself, with the same prefix, and writes down which servers it uses: nothing tells when it ends.
      module Ractors
        class << self
          # In a forked worker, before its tests.
          def prepare(worker)
            @reader, @writer = IO.pipe(binmode: true)
            @known = [worker.prefix, @writer.fileno].freeze # all that a Ractor can read of these
          end

          def worker
            ::Ractor.current[:fast_rspec_redis] ||= Worker.new(@known ? @known.first : refuse)
          end

          def write_down(_prefix, *server)
            line = "#{[Marshal.dump(server)].pack('m0')}\n"
            IO.for_fd(@known.last, 'wb', autoclose: false).syswrite(line)
          rescue TypeError, IOError, SystemCallError
            nil # a certificate, or a test has closed our pipe
          end

          # What they have written down, as Redis.link takes it.
          def servers
            text = @reader&.read_nonblock(1 << 20, exception: false)
            text.is_a?(String) ? text.lines.map { |line| Marshal.load(line.unpack1('m')) } : [] # rubocop:disable Security/MarshalLoad -- written by us
          rescue IOError, SystemCallError
            []
          end

          private

          def refuse
            raise Isolation::Error, <<~TEXT.tr("\n", ' ').strip
              fast_rspec cannot tell which of the worker threads has started this Ractor, and so which keys on Redis it
              may use. Run its test with FAST_RSPEC_WORKERS=1.
            TEXT
          end
        end
      end
    end
  end
end
