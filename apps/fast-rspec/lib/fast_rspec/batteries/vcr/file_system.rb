# frozen_string_literal: true

require 'fileutils'

module VCR
  class Cassette
    class Persisters < Registry
      # Cassettes as files. Several test processes may record at once, so a file is replaced in one
      # step, and `exclusively` lets a cassette look at the current file before replacing it.
      module FileSystem
        extend self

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

        # One writer per cassette at a time, across processes and threads. The lock is a file in
        # the system's temporary directory, for as long as somebody holds it.
        def exclusively(file_name)
          require 'zlib'
          id = Zlib.crc32(absolute_path_to_file(file_name).to_s)
          path = File.join(lock_directory, "vcr-#{Process.uid}-#{id}.lock")
          loop do
            File.open(path, File::RDWR | File::CREAT, 0o600) do |lock|
              lock.flock(File::LOCK_EX)
              # Whoever had it before us has deleted it, and the next one makes another.
              next unless still_at?(path, lock)

              begin
                return yield
              ensure
                File.delete(path)
              end
            end
          end
        end

        private

        # Dir.tmpdir differs between shells, so it is only for where nothing else may be written to.
        def lock_directory
          require 'etc'
          require 'tmpdir'
          File.writable?(Etc.systmpdir) ? Etc.systmpdir : Dir.tmpdir
        end

        # Not File.identical?, which on JRuby and TruffleRuby compares an open file by its path.
        def still_at?(path, file)
          File.stat(path).ino == file.stat.ino
        rescue Errno::ENOENT
          false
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
