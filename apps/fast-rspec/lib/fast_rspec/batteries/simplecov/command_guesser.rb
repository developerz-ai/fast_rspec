# frozen_string_literal: true

module SimpleCov
  # The default command_name: what kind of suite is this, and which part of it.
  module CommandGuesser
    EXECUTABLES = { 'rspec' => 'RSpec', 'cucumber' => 'Cucumber Features' }.freeze
    # A path must begin at a word or directory: `latest/` is no test.
    COMMANDS = {
      %r{(?<![^\s/\\])test/(?:functional/|\{.*functional.*\}/)} => 'Functional Tests',
      %r{(?<![^\s/\\])test/integration/} => 'Integration Tests',
      %r{(?<![^\s/\\])test/} => 'Unit Tests',
      %r{(?<![^\s/\\])spec(?=[\s/\\]|\z)} => 'RSpec',
      %r{(?<![^\s/\\])(?:cucumber|features)(?=[\s/\\]|\z)} => 'Cucumber Features'
    }.freeze
    private_constant :EXECUTABLES, :COMMANDS

    class << self
      attr_reader :original_run_command
      attr_writer :original_program_name

      def original_run_command=(command)
        @original_program_name = nil
        @original_run_command = command
      end

      def original_program_name = @original_program_name || original_run_command.to_s[/\S+/]

      def guess = [framework, worker].compact.join(' ')

      private

      def framework
        EXECUTABLES[File.basename(original_program_name.to_s, '.*')] ||
          COMMANDS.find { |pattern, _name| pattern.match?(original_run_command) }&.last ||
          from_defined_constants
      end

      # One of parallel_tests' processes stores its result under a name of its own.
      def worker
        groups, number = ENV.values_at('PARALLEL_TEST_GROUPS', 'TEST_ENV_NUMBER')
        "(#{number.empty? ? 1 : number}/#{groups})" if groups && number
      end

      def from_defined_constants
        return 'RSpec' if defined?(::RSpec)
        return 'Unit Tests' if defined?(::Test::Unit)
        return 'Minitest' if defined?(::Minitest)

        warn 'SimpleCov failed to recognize the test framework and/or suite used. ' \
             "Please specify manually using SimpleCov.command_name 'Unit Tests'."
        'Unknown Test Framework'
      end
    end
  end
end
