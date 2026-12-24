# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # In a forked worker, collects what examples and the programs they start print, by
      # redirecting the file descriptors themselves.
      class CapturedOutput
        def initialize
          @files = { out: redirect($stdout), err: redirect($stderr) }.compact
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

        # Returns the file that it goes to. The stream itself knows nothing of it: reopened, it would be a File, and
        # have lost its settings and the methods that a helper has defined on it. A StringIO, which a project may
        # have put in its place, has no descriptor and keeps what is printed.
        def redirect(stream)
          descriptor = stream.fileno or return
          file = temporary_file
          IO.for_fd(descriptor, 'w', autoclose: false).reopen(file)
          file
        end

        # It has no name, or a worker that is killed would leave it. Appending, as other processes may write to it
        # too. The tempfile library would take longer to load than the rest of RSpec's core.
        def temporary_file = nameless_file || unlinked_file

        # Linux makes them so, on most file systems.
        def nameless_file
          File.new(directory, File::RDWR | File::TMPFILE | File::APPEND, 0o600) if File.const_defined?(:TMPFILE)
        rescue Errno::EOPNOTSUPP, Errno::EISDIR
          nil
        end

        # Elsewhere the name is gone at once.
        def unlinked_file
          path = File.join(directory, "fast_rspec-#{Process.pid}-#{Random.urandom(8).unpack1('H*')}")
          file = File.new(path, File::RDWR | File::CREAT | File::EXCL | File::APPEND, 0o600)
          File.unlink(path)
          file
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
