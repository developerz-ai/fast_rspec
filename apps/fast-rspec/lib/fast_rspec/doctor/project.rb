# frozen_string_literal: true

module FastRspec
  class Doctor
    # The files of the project, by their names as seen from its directory.
    class Project
      attr_reader :root

      def initialize(root)
        @root = root
      end

      def repository = @repository ||= Repository.new(@root)
      def files(patterns) = Dir.glob(patterns, base: @root).select { |name| File.file?(path(name)) }.sort
      def path(file) = File.join(@root, file)
      def read(file) = File.read(path(file), encoding: 'BINARY')
      def rails? = File.exist?(path('bin/rails'))

      def some(files) = files.size > 3 ? "#{files.first(2).join(', ')} and #{files.size - 2} more" : files.join(', ')

      # "test/a_test.rb:3"
      def place(file, pattern)
        index = read(file).lines.index { |line| line.match?(pattern) }
        "#{file}:#{index + 1}" if index
      end

      # RubyGems and Bundler write these scripts: `load Gem.bin_path("rspec-core", "rspec")`.
      def starts?(gem, script) = File.read(script, encoding: 'BINARY').match?(/bin_path\(["']#{gem}["']/)
    end
  end
end
