# frozen_string_literal: true

require_relative 'utilities'

module RSpec
  module Core
    module Bisect
      # The search: leaves out half of the passing examples at a time for as long as the
      # failures still occur, and looks into both halves when neither can be left out.
      class ExampleMinimizer
        # Positions among the passing examples, for messages.
        ExampleRange = Struct.new(:start, :finish) do
          def description
            start == finish ? "example #{start}" : "examples #{start}-#{finish}"
          end
        end

        attr_reader :shell_command, :runner, :all_example_ids, :failed_example_ids
        attr_accessor :remaining_ids

        def initialize(shell_command, runner, notifier)
          @shell_command = shell_command
          @runner = runner
          @notifier = notifier
        end

        def find_minimal_repro
          run_original_suite
          _, duration = track_duration { bisect(non_failing_example_ids) }
          notify(:bisect_complete, duration: duration,
                                   original_non_failing_count: non_failing_example_ids.size,
                                   remaining_count: remaining_ids.size)
          currently_needed_ids
        end

        def bisect(candidate_ids)
          notify(:bisect_dependency_check_started)
          if expected_failures_occur_with?([])
            notify(:bisect_dependency_check_failed)
            self.remaining_ids = []
            return
          end

          notify(:bisect_dependency_check_passed)
          bisect_over(candidate_ids)
        end

        def bisect_over(candidate_ids)
          return if candidate_ids.one?

          notify(:bisect_round_started, candidate_range: example_range(candidate_ids),
                                        candidates_count: candidate_ids.size)
          halves = candidate_ids.each_slice((candidate_ids.size / 2.0).ceil).to_a
          unneeded, duration = track_duration do
            halves.find { |half| expected_failures_occur_with?(remaining_ids - half) }
          end

          return ignore(unneeded, candidate_ids, duration) if unneeded

          notify(:bisect_round_detected_multiple_culprits, duration: duration)
          halves.each { |half| bisect_over(half) }
        end

        def currently_needed_ids = remaining_ids + failed_example_ids

        def repro_command_for_currently_needed_ids
          return '(Not yet enough information to provide any repro command)' unless remaining_ids

          shell_command.repro_command_from(currently_needed_ids)
        end

        private

        def run_original_suite
          notify(:bisect_starting, original_cli_args: shell_command.original_cli_args,
                                   bisect_runner: runner.class.name)
          results, duration = track_duration { runner.original_results }
          @all_example_ids = results.all_example_ids
          @failed_example_ids = results.failed_example_ids
          @remaining_ids = non_failing_example_ids
          if @failed_example_ids.empty?
            raise BisectFailedError,
                  "\n\nNo failures found. Bisect only works in the presence of one or more failing examples."
          end

          notify(:bisect_original_run_complete, failed_example_ids: failed_example_ids,
                                                non_failing_example_ids: non_failing_example_ids,
                                                duration: duration)
        end

        def ignore(ids, candidate_ids, duration)
          self.remaining_ids -= ids
          notify(:bisect_round_ignoring_ids, ids_to_ignore: ids, ignore_range: example_range(ids),
                                             remaining_ids: remaining_ids, duration: duration)
          bisect_over(candidate_ids - ids)
        end

        def non_failing_example_ids
          @non_failing_example_ids ||= all_example_ids - failed_example_ids
        end

        def example_range(ids)
          ExampleRange.new(*[ids.first, ids.last].map { |id| non_failing_example_ids.index(id) + 1 })
        end

        def expected_failures_occur_with?(ids)
          ids_to_run = all_example_ids & (ids + failed_example_ids)
          notify(:bisect_individual_run_start, command: shell_command.repro_command_from(ids_to_run),
                                               ids_to_run: ids_to_run)
          results, duration = track_duration { runner.run(ids_to_run) }
          notify(:bisect_individual_run_complete, duration: duration, results: results)

          abort_if_ordering_inconsistent(results)
          (failed_example_ids - results.failed_example_ids).empty?
        end

        def abort_if_ordering_inconsistent(results)
          ran = results.all_example_ids
          return if all_example_ids.intersection(ran) == ran

          raise BisectFailedError,
                "\n\nThe example ordering is inconsistent. `--bisect` relies upon consistent ordering (e.g. by " \
                "passing `--seed` if you're using random ordering) to work properly."
        end

        def track_duration
          started = Core::Time.now
          [yield, Core::Time.now - started]
        end

        def notify(...)
          @notifier.publish(...)
        end
      end
    end
  end
end
