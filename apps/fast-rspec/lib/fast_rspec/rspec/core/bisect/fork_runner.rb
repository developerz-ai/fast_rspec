# frozen_string_literal: true

require 'stringio'
require_relative 'utilities'
require 'fast_rspec/rspec/core/formatters/base_bisect_formatter'

module RSpec
  module Core
    module Bisect
      # Runs subsets of the suite in forks of this process, which has already loaded whatever
      # `--require` names. Much faster than ShellRunner, but state from loading is shared.
      class ForkRunner
        def self.start(shell_command, spec_runner)
          runner = new(shell_command, spec_runner)
          yield runner
        ensure
          runner.shutdown
        end

        # What messages call this runner.
        def self.name = :fork

        def initialize(shell_command, spec_runner)
          @shell_command = shell_command
          @channel = Channel.new
          @run_dispatcher = RunDispatcher.new(spec_runner, @channel)
        end

        def run(locations)
          dispatch_run(ExampleSetDescriptor.new(locations, original_results.failed_example_ids))
        end

        def original_results
          @original_results ||= dispatch_run(ExampleSetDescriptor.new(@shell_command.original_locations, []))
        end

        def shutdown
          @channel.close
        end

        private

        def dispatch_run(run_descriptor)
          @run_dispatcher.dispatch_specs(run_descriptor)
          result = @channel.receive
          raise BisectFailedError.for_failed_spec_run(result) if result.is_a?(String)

          result
        end

        # @private
        class CaptureFormatter < Formatters::BaseBisectFormatter
          attr_accessor :results
          alias notify_results results=
        end

        # @private
        class RunDispatcher
          def initialize(runner, channel)
            @runner = runner
            @channel = channel
            @spec_output = StringIO.new
            config = runner.configuration
            config.reset_reporter
            config.output_stream = @spec_output
            config.error_stream = @spec_output
          end

          def dispatch_specs(run_descriptor)
            Process.detach(fork { run_specs(run_descriptor) })
          end

          private

          # Sends the results or, if there are none, the output, which should explain why.
          def run_specs(run_descriptor)
            $stdout = $stderr = @spec_output
            formatter = CaptureFormatter.new(run_descriptor.failed_example_ids)
            load_specs(run_descriptor.all_example_ids, formatter)
            @runner.run_specs(@runner.world.ordered_example_groups)

            results = formatter.results
            @channel.send(results.nil? || results.all_example_ids.empty? ? @spec_output.string : results)
          end

          def load_specs(ids, formatter)
            config = @runner.configuration
            config.files_or_directories_to_run = ids
            config.formatter = formatter
            config.load_spec_files
            @runner.world.announce_filters
          end
        end
      end
    end
  end
end
