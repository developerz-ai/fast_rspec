# frozen_string_literal: true

require_relative 'shell_command'
require_relative 'example_minimizer'
require_relative 'utilities'
require 'fast_rspec/rspec/core/formatters/bisect_progress_formatter'

module RSpec
  module Core
    module Bisect
      # Connects the parts of a bisect: the runner, the search and its output.
      class Coordinator
        # Returns whether a reproduction command was found.
        def self.bisect_with(spec_runner, original_cli_args, formatter)
          new(spec_runner, original_cli_args, formatter).bisect
        end

        def initialize(spec_runner, original_cli_args, formatter)
          @spec_runner = spec_runner
          @shell_command = ShellCommand.new(original_cli_args)
          @notifier = Notifier.new(formatter)
        end

        def bisect
          @notifier.publish(:bisect_repro_command, repro: find_repro)
          true
        rescue BisectFailedError => e
          @notifier.publish(:bisect_failed, failure_explanation: e.message)
          false
        ensure
          @notifier.publish(:close)
        end

        private

        def find_repro
          runner_class = @spec_runner.configuration.bisect_runner_class
          runner_class.start(@shell_command, @spec_runner) do |runner|
            minimizer = ExampleMinimizer.new(@shell_command, runner, @notifier)
            report_progress_when_interrupted(minimizer)
            minimizer.find_minimal_repro
            minimizer.repro_command_for_currently_needed_ids
          end
        end

        # A bisect can take long; what it has found so far may already be good enough.
        def report_progress_when_interrupted(minimizer)
          trap('INT') do
            @notifier.publish(:bisect_aborted, repro: minimizer.repro_command_for_currently_needed_ids)
            exit(1)
          end
        end
      end
    end
  end
end
