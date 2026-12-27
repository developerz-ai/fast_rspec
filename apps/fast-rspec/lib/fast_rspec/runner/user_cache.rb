# frozen_string_literal: true

module FastRspec
  module Runner
    # Where the runtime log of a project without a tmp/ is: in the directory in which programs keep what
    # they can do without. The file is named after the project's path.
    class UserCache
      # No file system in use has longer names than 255 bytes, and a new file has a longer one at first.
      LONGEST = 240

      # The log, and what `--changed` and `report` keep beside it.
      SUFFIX = /\.(?:log|(?:changed|failed)-(?:rspec|minitest))\z/

      # Not possible in the name of a file, on one system or another.
      ESCAPES = { '%' => '%25', '/' => '%2F', ':' => '%3A', '\\' => '%5C' }.freeze

      def initialize(root, env = ENV)
        @root = root
        @env = env
      end

      # Nil if there is no place for it, or no use: a temporary project never comes back.
      def path
        return if directory.nil? || temporary? || !possible?

        name = "#{@root.b.gsub(%r{[%/:\\]}, ESCAPES)}.log".force_encoding(@root.encoding)
        File.join(directory, name) if name.bytesize <= LONGEST
      end

      def make_directory = missing.reverse_each { |path| make(path) }

      # Forgets the projects that are gone.
      def prune
        Dir.each_child(directory) do |name|
          next unless SUFFIX.match?(name.b)

          root = name.b.sub(SUFFIX, '').gsub(/%(?:25|2F|3A|5C)/, ESCAPES.invert)
          File.delete(File.join(directory, name)) unless File.directory?(root)
        rescue Errno::ENOENT
          next # another run was quicker
        end
      end

      private

      def directory = @directory ||= base && File.join(base, 'fast_rspec')

      def base
        given = @env.fetch('XDG_CACHE_HOME', '')
        return given if File.absolute_path?(given)

        home = @env.fetch('HOME', '')
        return unless File.absolute_path?(home) && File.directory?(home)

        File.join(home, RbConfig::CONFIG['host_os'].include?('darwin') ? 'Library/Caches' : '.cache')
      end

      def temporary?
        given = @env.values_at('TMPDIR', 'TMP', 'TEMP').compact.first || '/tmp'
        File.directory?(given) && @root.start_with?("#{File.realpath(given)}/")
      end

      def possible?
        existing = missing.any? ? File.dirname(missing.last) : directory
        File.directory?(existing) && File.writable?(existing)
      end

      # From ours upwards. Even the topmost can be, if that is a drive.
      def missing
        Enumerator.produce(directory) { |path| File.dirname(path) }
                  .take_while { |path| !File.exist?(path) && path != File.dirname(path) }
      end

      def make(path)
        Dir.mkdir(path, 0o700)
      rescue Errno::EEXIST
        nil
      end
    end
  end
end
