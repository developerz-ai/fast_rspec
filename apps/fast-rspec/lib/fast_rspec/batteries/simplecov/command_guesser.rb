# frozen_string_literal: true

module SimpleCov
  # The default command_name: what kind of suite is this?
  module CommandGuesser
    COMMANDS = {
      %r{test/functional/|test/\{.*functional.*\}/} => 'Functional Tests',
      %r{test/integration/} => 'Integration Tests',
      %r{test/} => 'Unit Tests',
      /spec/ => 'RSpec',
      /cucumber|features/ => 'Cucumber Features'
    }.freeze

    class << self
      attr_accessor :original_run_command

      def guess = from_env || from_command_line_options || from_defined_constants

      private

      def from_env
        groups = ENV.fetch('PARALLEL_TEST_GROUPS', nil)
        number = ENV.fetch('TEST_ENV_NUMBER', nil)
        "(#{number.empty? ? 1 : number}/#{groups})" if groups && number
      end

      def from_command_line_options
        COMMANDS.each { |pattern, name| return name if pattern.match?(original_run_command) }
        nil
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
