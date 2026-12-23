# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # In a forked worker, collects what examples and the programs they start print, by
      # redirecting the file descriptors themselves.
      class CapturedOutput
        def initialize
          @files = { out: redirect($stdout), err: redirect($stderr) }
          @taken = { out: 0, err: 0 }
        end

        # Everything is captured from the start.
        def during = yield

        # Yields what has been printed since the last call.
        def take
          $stdout.flush
          $stderr.flush
          @files.each do |name, file|
            printed = file.size - @taken[name]
            next if printed.zero?

            yield name, file.pread(printed, @taken[name]).force_encoding(Encoding.default_external)
            @taken[name] += printed
          end
        end

        private

        # Returns what to read it from. The stream stays one that can only be written to: RSpec's matchers look
        # into those that can be read.
        def redirect(stream)
          reading, writing = two_ends
          stream.reopen(writing)
          writing.close
          reading
        end

        # Of a file that has no name by then, or a worker that is killed would leave it. Appending, as other
        # processes may write to it too. The tempfile library would take longer to load than the rest of
        # RSpec's core.
        def two_ends
          path = File.join(directory, "fast_rspec-#{Process.pid}-#{Random.urandom(8).unpack1('H*')}")
          reading = File.new(path, File::RDONLY | File::CREAT | File::EXCL, 0o600)
          writing = File.new(path, File::WRONLY | File::APPEND)
          File.unlink(path)
          [reading, writing]
        end

        # Containers may have no /tmp, or none that can be written to.
        def directory
          places = [ENV.fetch('TMPDIR', nil), '/tmp', '/var/tmp', Dir.pwd].compact
          places.find { |place| File.directory?(place) && File.writable?(place) } ||
            raise(FastRspec::Error, "nowhere to keep what examples print: cannot write to #{places.join(', ')}")
        end
      end
    end
  end
end
