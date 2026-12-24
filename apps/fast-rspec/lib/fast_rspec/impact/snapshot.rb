# frozen_string_literal: true

require 'digest'

module FastRspec
  module Impact
    # The content of the project's files at one moment, as a digest for each. By name: relative to the root, or
    # the whole path of a file outside of it, such as one of an engine that the Gemfile has by `path:`.
    class Snapshot
      # What tools and tests leave behind or gems bring along: wherever it is, or only at the root.
      ANYWHERE = %w[.git .hg .svn .jj node_modules .bundle .idea .vscode .claude .ruby-lsp .yardoc].freeze
      AT_ROOT = ['tmp', 'log', 'coverage', 'storage', 'vendor/bundle', 'vendor/cache', Runner::RuntimeLog::TIMINGS].freeze
      # Databases, and what editors have beside a file as long as it is open.
      FILES = %r{\A(?:.*/)?db/[^/]*\.sqlite3?(?:-\w+)?\z|(?:\A|/)(?:\.DS_Store|\.?#[^/]*|[^/]*~|\.[^/]*\.sw\w)\z}

      attr_reader :root, :digests

      # `outside` has directories and files beyond the root that count as well.
      def initialize(root, outside: [])
        @root = File.realpath(root)
        @outside = outside
        @digests = {}
        add_directory(@root, '', '')
        directories, files = outside.partition { |path| File.directory?(path) }
        directories.each { |path| add_directory(path, "#{path}/", '') }
        files.each { |path| add(path, path, path) unless @digests.key?(path) }
      end

      # Whether RubyGems or Ruby itself has put it there.
      def self.of_a_gem?(path)
        @gems ||= begin
          directories = [*Gem.path, *RbConfig::CONFIG.values_at('rubylibprefix', 'sitedir', 'vendordir')].compact
          directories = directories.select { |directory| File.directory?(directory) }
          (directories + directories.map { |directory| File.realpath(directory) }).uniq.map { |known| "#{known}/" }
        end
        path.start_with?(*@gems)
      end

      # The same files, and those that have come since, as they are now.
      def renewed = Snapshot.new(@root, outside: @outside | @digests.keys.select { |name| name.start_with?('/') })

      # What a file that Ruby has loaded is called here: also one that has come since. Nil for one of a gem, or
      # of what is left out above.
      def name_of(path)
        name = path.delete_prefix("#{@root}/")
        return name if @digests.key?(name)
        return if name == path ? !path.start_with?('/') || foreign?(path) : left_out?(name)

        # Nobody knew of a file outside before it was loaded.
        name if name != path || add(path, path, path)
      end

      # The name of a file that was here at the beginning.
      def known(path)
        name = File.expand_path(path).delete_prefix("#{@root}/")
        name if @digests.key?(name)
      end

      # Nil for a file that is gone.
      def read(name) = content(File.expand_path(name, @root))

      private

      def content(path)
        File.binread(path)
      rescue SystemCallError
        nil
      end

      # Whether that is so because of it itself, or because of a directory that it is in.
      def left_out?(name)
        parts = name.split('/')
        parts.each_index.any? { |last| skip?(parts[last], parts[0..last].join('/')) }
      end

      def skip?(name, place) = ANYWHERE.include?(name) || AT_ROOT.include?(place) || place.match?(FILES)

      # Its files are named after `prefix`, and `place` is where it is in the project or in that part of it.
      def add_directory(path, prefix, place)
        Dir.each_child(path) do |child|
          file = File.join(path, child)
          name = child.scrub
          add(file, prefix + name, place + name) unless file == @root || skip?(name, place + name)
        end
      rescue SystemCallError
        nil # not for us to read
      end

      # A link to somewhere in the project adds nothing, and could lead back here.
      def add(path, name, place)
        if File.file?(path)
          content = content(path)
          return content && @digests[name] = Digest::SHA256.hexdigest(content)[0, 32]
        end
        return unless File.directory?(path)

        add_directory(path, "#{name}/", "#{place}/") unless File.symlink?(path) && related?(File.realpath(path))
      end

      # Ours, too, if we are not a gem that is part of the project.
      def foreign?(path) = path.start_with?(LIB) || self.class.of_a_gem?(path)

      def related?(path) = "#{path}/".start_with?("#{@root}/") || @root.start_with?("#{path}/")
    end
  end
end
