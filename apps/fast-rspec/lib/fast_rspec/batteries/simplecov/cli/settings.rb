# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/internals'

module SimpleCov
  module CLI
    # Where the project has its reports, which its .simplecov may say.
    class Settings
      DEFAULT_DIRECTORY = 'coverage'
      # For the .simplecov: who is reading it, and that no profile or format has to be ready.
      ENVIRONMENT = { 'SIMPLECOV_CLI' => '1', 'SIMPLECOV_NO_DEFAULTS' => '1' }.freeze

      attr_reader :coverage_dir, :config_file

      def initialize(stderr)
        @config_file = FastRspec::Batteries::SimpleCov::ConfigFiles.project_file(Dir.pwd)
        @coverage_dir = config_file ? configured_directory(stderr) : DEFAULT_DIRECTORY
      end

      # Whether the .simplecov failed, so that the reports may be elsewhere.
      def misread? = @misread ? true : false

      def report = File.join(coverage_dir, 'coverage.json')
      def page = File.join(coverage_dir, 'index.html')
      def resultset = File.join(coverage_dir, '.resultset.json')

      # The path as it is within the project.
      def relative(path)
        @root ||= "#{File.expand_path(CLI.utf8(::SimpleCov.respond_to?(:root) ? ::SimpleCov.root : Dir.pwd))}/"
        path.delete_prefix(@root)
      end

      private

      def configured_directory(stderr)
        with_environment do
          require 'simplecov'
          FastRspec::Batteries::SimpleCov::ConfigFiles.read(config_file)
          ::SimpleCov.coverage_dir
        end
      rescue ScriptError, StandardError => e
        @misread = true
        stderr.puts("simplecov: failed to read coverage_dir from #{config_file}: #{e.class}: #{e.message}")
        DEFAULT_DIRECTORY
      end

      def with_environment
        before = ENVIRONMENT.to_h { |name, _value| [name, ENV.fetch(name, nil)] }
        ENV.update(ENVIRONMENT)
        yield
      ensure
        ENV.update(before)
      end
    end
  end
end
