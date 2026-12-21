# frozen_string_literal: true

require_relative 'base_text_formatter'

module RSpec
  module Core
    module Formatters
      # The progress of `--bisect`.
      class BisectProgressFormatter < BaseTextFormatter
        SEPARATOR = '=' * 80
        FORK_NOTE = <<~NOTE.freeze

          #{SEPARATOR}
          NOTE: this bisect run used `config.bisect_runner = :fork`, which generally
          provides significantly faster bisection runs than the old shell-based runner,
          but may inaccurately report that no non-failures are required. If this result
          is unexpected, consider setting `config.bisect_runner = :shell` and trying again.
          #{SEPARATOR}
        NOTE

        def initialize(output, bisect_runner)
          super(output)
          @bisect_runner = bisect_runner
        end

        def bisect_starting(notification)
          @round_count = 0
          output.puts bisect_started_message(notification)
          output.print 'Running suite to find failures...'
        end

        def bisect_original_run_complete(notification)
          failures = Helpers.pluralize(notification.failed_example_ids.size, 'failing example')
          others = Helpers.pluralize(notification.non_failing_example_ids.size, 'non-failing example')
          output.puts duration(notification)
          output.puts "Starting bisect with #{failures} and #{others}."
        end

        def bisect_dependency_check_started(_notification)
          output.print 'Checking that failure(s) are order-dependent..'
        end

        def bisect_dependency_check_passed(_notification)
          output.puts ' failure appears to be order-dependent'
        end

        def bisect_dependency_check_failed(_notification)
          output.puts ' failure(s) do not require any non-failures to run first'
          output.puts FORK_NOTE if @bisect_runner == :fork
        end

        def bisect_round_started(notification, include_trailing_space = true) # rubocop:disable Style/OptionalBooleanParameter -- public signature
          @round_count += 1
          range = notification.candidate_range.description
          output.print "\nRound #{@round_count}: bisecting over non-failing #{range}#{' ' if include_trailing_space}"
        end

        def bisect_round_ignoring_ids(notification)
          output.print " ignoring #{notification.ignore_range.description}#{duration(notification)}"
        end

        def bisect_round_detected_multiple_culprits(notification)
          output.print " multiple culprits detected - splitting candidates#{duration(notification)}"
        end

        def bisect_individual_run_complete(_notification)
          output.print '.'
        end

        def bisect_complete(notification)
          output.puts "\nBisect complete! Reduced necessary non-failing examples " \
                      "from #{notification.original_non_failing_count} to #{notification.remaining_count} in " \
                      "#{Helpers.format_duration(notification.duration)}."
        end

        def bisect_repro_command(notification)
          output.puts "\nThe minimal reproduction command is:\n  #{notification.repro}"
        end

        def bisect_failed(notification)
          output.puts "\nBisect failed! #{notification.failure_explanation}"
        end

        def bisect_aborted(notification)
          output.puts "\n\nBisect aborted!"
          output.puts "\nThe most minimal reproduction command discovered so far is:\n  #{notification.repro}"
        end

        private

        def bisect_started_message(notification)
          "Bisect started using options: #{notification.original_cli_args.join(' ').inspect}"
        end

        def duration(notification)
          " (#{Helpers.format_duration(notification.duration)})"
        end
      end

      # `--bisect=verbose`: also shows every command and the ids involved.
      class BisectDebugFormatter < BisectProgressFormatter
        def bisect_original_run_complete(notification)
          output.puts duration(notification)
          output.puts " - #{describe_ids('Failing examples', notification.failed_example_ids)}"
          output.puts " - #{describe_ids('Non-failing examples', notification.non_failing_example_ids)}"
        end

        def bisect_individual_run_start(notification)
          output.print "\n - Running: #{notification.command}"
        end

        def bisect_individual_run_complete(notification)
          output.print duration(notification)
        end

        def bisect_dependency_check_passed(_notification)
          output.print "\n - Failure appears to be order-dependent"
        end

        def bisect_dependency_check_failed(_notification)
          output.print "\n - Failure is not order-dependent"
        end

        def bisect_round_started(notification)
          super(notification, false)
        end

        def bisect_round_ignoring_ids(notification)
          output.print "\n - #{describe_ids('Examples we can safely ignore', notification.ids_to_ignore)}"
          output.print "\n - #{describe_ids('Remaining non-failing examples', notification.remaining_ids)}"
        end

        def bisect_round_detected_multiple_culprits(_notification)
          output.print "\n - Multiple culprits detected - splitting candidates"
        end

        private

        def describe_ids(description, ids)
          lines = Helpers.organize_ids(ids).map { |id| "    - #{id}" }
          "#{description} (#{ids.size}):\n#{lines.join("\n")}"
        end

        def bisect_started_message(notification)
          "#{super} and bisect runner: #{notification.bisect_runner.inspect}"
        end
      end
    end
  end
end
