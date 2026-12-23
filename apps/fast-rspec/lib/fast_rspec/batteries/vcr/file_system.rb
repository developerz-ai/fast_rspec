# frozen_string_literal: true

require 'fileutils'

module VCR
  class Cassette
    class Persisters < Registry
      # Cassettes as files. Several test processes may record at once, so a file is replaced in one
      # step, and `exclusively` lets a cassette look at the current file before replacing it.
      module FileSystem
        extend self

        @lock = Mutex.new

        attr_reader :storage_location

        def storage_location=(dir)
          FileUtils.mkdir_p(dir) if dir
          @storage_location = dir && File.realpath(dir)
        end

        def [](file_name)
          path = absolute_path_to_file(file_name)
          File.binread(path) if path && File.exist?(path)
        end

        def []=(file_name, content)
          path = absolute_path_to_file(file_name)
          FileUtils.mkdir_p(File.dirname(path))
          temporary = "#{path}.#{Process.pid}-#{Thread.current.object_id}.tmp"
          File.binwrite(temporary, content)
          File.rename(temporary, path)
        ensure
          FileUtils.rm_f(temporary) if temporary
        end

        def absolute_path_to_file(file_name)
          File.join(storage_location, sanitized(file_name)) if storage_location
        end

        # One writer at a time, across threads and processes. The lock is on the directory of the cassettes:
        # it leaves no file, and is the same for all who write there.
        def exclusively(_file_name)
          return yield if @lock.owned? # a hook that records a cassette while another is written

          @lock.synchronize do
            directory = lock(storage_location)
            yield
          ensure
            unlock(directory) if directory
          end
        end

        private

        # nil where that cannot be done (on NFS or Windows, say). Of two processes that record one cassette
        # the last one wins there, as it does without a lock.
        def lock(path)
          directory = File.new(path)
          directory.flock(File::LOCK_EX)
          directory
        rescue SystemCallError
          directory&.close
        end

        # Closing it is not enough if another thread has forked meanwhile: the child has it open, too.
        def unlock(directory)
          directory.flock(File::LOCK_UN)
          directory.close
        end

        # Everything but the extension is made safe for a file name; directories are kept.
        def sanitized(file_name)
          extension = file_name.to_s[%r{\.[^./]*\z}].to_s
          name = "#{file_name.to_s.delete_suffix(extension).gsub(%r{[^[:word:]\-/]+}, '_')}#{extension}"
          downcase? ? name.downcase : name
        end

        def downcase?
          VCR.configuration.default_cassette_options.dig(:persister_options, :downcase_cassette_names)
        end
      end
    end
  end
end
