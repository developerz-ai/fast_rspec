# frozen_string_literal: true

module FastRspec
  module Impact
    # Which files are the project's. By name: relative to the root, or the whole path of a file outside of it, such as
    # one of an engine that the Gemfile has by `path:`.
    class Tree
      # What tools and tests leave behind or gems bring along: wherever it is, or only at the root.
      ANYWHERE = %w[.git .hg .svn .jj node_modules .bundle .idea .vscode .claude .ruby-lsp .yardoc].freeze
      AT_ROOT = ['tmp', 'log', 'coverage', 'storage', 'vendor/bundle', 'vendor/cache', Runner::RuntimeLog::TIMINGS].freeze
      # Databases, and what editors have beside a file as long as it is open.
      FILES = %r{\A(?:.*/)?db/[^/]*\.sqlite3?(?:-\w+)?\z|(?:\A|/)(?:\.DS_Store|\.?#[^/]*|[^/]*~|\.[^/]*\.sw\w)\z}

      class << self
        # That of the directory we are in, with what is part of the project elsewhere: gems by `path:`, a Gemfile.lock,
        # and whatever else the tests have loaded, by the names of files in their records.
        def of_project(names)
          root = File.realpath(Dir.pwd)
          gems = Gem.loaded_specs.each_value.map(&:full_gem_path).reject { |path| of_a_gem?(path) }
          lock = "#{ENV.fetch('BUNDLE_GEMFILE', nil)}.lock"
          paths = [*gems, lock, *names.select { |name| name.start_with?('/') }].select { |path| File.exist?(path) }
          new(root, outside: paths.map { |path| File.realpath(path) }.uniq
                                  .reject { |path| "#{path}/".start_with?("#{root}/") })
        end

        # Whether RubyGems or Ruby itself has put it there.
        def of_a_gem?(path)
          @gems ||= begin
            directories = [*Gem.path, *RbConfig::CONFIG.values_at('rubylibprefix', 'sitedir', 'vendordir')].compact
            directories = directories.select { |directory| File.directory?(directory) }
            (directories + directories.map { |directory| File.realpath(directory) }).uniq.map { |known| "#{known}/" }
          end
          path.start_with?(*@gems)
        end
      end

      attr_reader :root, :outside

      # `outside` has directories and files beyond the root that count as well.
      def initialize(root, outside: [])
        @root = File.realpath(root)
        @outside = outside
      end

      # Yields the path, the name and the File::Stat of each file, and of each directory.
      def each(&)
        directories, files = @outside.partition { |path| File.directory?(path) }
        walk(@root, '', '', &)
        directories.each { |path| walk(path, "#{path}/", '', &) }
        files.each { |path| visit(path, path, path, &) }
      end

      # Whether that is so because of the file itself, or because of a directory that it is in.
      def left_out?(name)
        parts = name.split('/')
        parts.each_index.any? { |last| skip?(parts[last], parts[0..last].join('/')) }
      end

      private

      def skip?(name, place) = ANYWHERE.include?(name) || AT_ROOT.include?(place) || place.match?(FILES)

      # What is in there is named after `prefix`, and `place` is where it is in the project or in that part of it.
      def walk(path, prefix, place, &)
        yield path, prefix, File.stat(path)
        Dir.each_child(path) do |child|
          file = File.join(path, child)
          name = child.scrub
          visit(file, prefix + name, place + name, &) unless file == @root || skip?(name, place + name)
        end
      rescue SystemCallError
        nil # not for us to read
      end

      # A link to somewhere in the project adds nothing, and could lead back here.
      def visit(path, name, place, &)
        stat = File.stat(path)
        return yield(path, name, stat) if stat.file?
        return unless stat.directory?

        walk(path, "#{name}/", "#{place}/", &) unless File.symlink?(path) && related?(File.realpath(path))
      rescue SystemCallError
        nil # gone by now, or a link to nowhere
      end

      def related?(path) = "#{path}/".start_with?("#{@root}/") || @root.start_with?("#{path}/")
    end
  end
end
