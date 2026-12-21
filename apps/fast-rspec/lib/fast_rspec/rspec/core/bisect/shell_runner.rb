# frozen_string_literal: true

require 'open3'
require_relative 'server'

module RSpec
  module Core
    module Bisect
      # Runs subsets of the suite in new processes: slow, but nothing is shared between runs.
      class ShellRunner
        def self.start(shell_command, _spec_runner)
          Server.run { |server| yield new(server, shell_command) }
        end

        # What messages call this runner.
        def self.name = :shell

        def initialize(server, shell_command)
          @server = server
          @shell_command = shell_command
        end

        def run(locations)
          run_locations(locations, original_results.failed_example_ids)
        end

        def original_results
          @original_results ||= run_locations(@shell_command.original_locations)
        end

        private

        # Locations go through the server, as they may be too many for a command line.
        def run_locations(*)
          @server.capture_run_results(*) do
            Open3.capture2e(@shell_command.bisect_environment_hash, @shell_command.command_for([], @server)).first
          end
        end
      end
    end
  end
end
