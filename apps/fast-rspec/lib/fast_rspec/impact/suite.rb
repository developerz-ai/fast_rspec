# frozen_string_literal: true

module FastRspec
  module Impact
    # The test files of one framework's suite, and the arguments it is to be started with.
    class Suite
      # Options that change nothing about which tests there are, or what these do; and those with a value.
      HARMLESS = %w[-b --backtrace --color --colour --no-color --no-colour --fail-fast -p --pride -q --quiet
                    -v --verbose -w --warnings].freeze
      HARMLESS_WITH_VALUE = %w[-f --format -o --out --order -s --seed --failure-exit-code --error-exit-code
                               --deprecation-out].freeze

      # `paths` has the places of the arguments that are paths.
      def initialize(framework, arguments, paths)
        @framework = framework
        @arguments = arguments
        @options = arguments.each_index.filter_map { |index| arguments[index] unless paths.include?(index) }
        @paths = arguments.values_at(*paths)
      end

      attr_reader :framework, :arguments

      # Whether it was not asked for certain files.
      def whole? = @paths.empty?

      # Whether the groups of a file are its own, and there whenever it is loaded, with whatever others.
      def by_file? = @framework == :rspec

      # Whether a file with tests is one for this framework.
      def runs?(file) = @framework == (CLI.spec?(file) ? :rspec : :minitest)

      # Those that were asked for.
      def files = @files ||= listing.files(@paths.map { |path| without_location(path) }.uniq)

      # Whether the file is one of the tests of the whole suite.
      def test?(name) = (@all ||= (listing.files([]) | files).to_set).include?(name)

      # Whether it can be loaded for its tests, if only by somebody who asks for it.
      def test_file?(name) = name.match?(%r{(?:\A|/)(?:test_[^/]*|[^/]*_test)\.rb\z}) && !name.match?(Doctor::HELPER)

      # Whether it is code of the other framework's suite. Data may well be shared.
      def others?(name) = !test?(name) && name.match?(@framework == :rspec ? %r{\Atest/.*\.rb\z} : %r{\Aspec/.*\.rb\z})

      # The arguments on which it depends what tests there are.
      def options
        places = @options.each_index.reject do |index|
          harmless?(@options[index]) || (index.positive? && HARMLESS_WITH_VALUE.include?(@options[index - 1]))
        end
        [*@options.values_at(*places), *located].join(' ')
      end

      # What the framework itself writes at the end of a run, wherever that is.
      def outputs = listing.outputs

      # The arguments for no more than these files, in the way they were asked for.
      def narrowed(files)
        paths = files.flat_map do |file|
          given = located.select { |path| listing.files([without_location(path)]).include?(file) }
          given.empty? ? [file] : given
        end
        [*@options, *listing.options_for_files, *paths]
      end

      private

      def listing = @listing ||= (@framework == :rspec ? SpecFiles : TestFiles).new(@options)

      def located = @paths.reject { |path| without_location(path) == path }

      def without_location(path) = path.sub(CLI::LOCATION, '')

      def harmless?(option)
        name, value = option.split('=', 2)
        HARMLESS.include?(option) || HARMLESS_WITH_VALUE.include?(option) ||
          (value && HARMLESS_WITH_VALUE.include?(name))
      end

      # By asking RSpec, for which .rspec and SPEC_OPTS may have patterns of their own.
      class SpecFiles
        def initialize(options)
          require 'rspec/core'
          @options = ::RSpec::Core::ConfigurationOptions.new(options).options
        end

        def files(paths)
          configuration = ::RSpec::Core::Configuration.new
          @options.slice(:default_path, :pattern, :exclude_pattern).each do |name, value|
            configuration.public_send(:"#{name}=", value)
          end
          configuration.files_or_directories_to_run = paths.empty? ? [configuration.default_path] : paths
          configuration.files_to_run.map { |path| path.delete_prefix("#{Dir.pwd}/") }.select { |path| File.file?(path) }
        end

        def outputs = [::RSpec.configuration.example_status_persistence_file_path].compact

        # A pattern that is relative to the project adds its files to those that are named.
        def options_for_files
          return [] unless @options.key?(:pattern)

          ['--pattern', ::RSpec::Core::Configuration::SpecFiles::DEFAULT_PATTERN]
        end
      end

      # As `rails test` finds them, or our `minitest`.
      class TestFiles
        def initialize(_options)
          @rails = File.exist?('bin/rails')
        end

        def files(paths)
          return Dir[ENV['DEFAULT_TEST'] || 'test/**/*_test.rb'] - Dir[excluded] if @rails && paths.empty?

          paths = ['test'] if paths.empty?
          paths.flat_map { |path| File.directory?(path) ? Dir[File.join(path, pattern)].grep_v(Doctor::HELPER) : path }
               .map { |path| File.expand_path(path).delete_prefix("#{Dir.pwd}/") }.uniq.sort
        end

        def outputs = []
        def options_for_files = []

        private

        def excluded = ENV['DEFAULT_TEST_EXCLUDE'] || 'test/{system,dummy,fixtures}/**/*_test.rb'

        def pattern
          return '**/*_test.rb' if @rails

          require 'minitest/path_expander'
          ::Minitest::PathExpander::TEST_GLOB
        end
      end
    end
  end
end
