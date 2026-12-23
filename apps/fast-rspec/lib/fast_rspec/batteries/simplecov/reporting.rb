# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/formatter'

module SimpleCov
  # What happens when the process ends: the report, the thresholds and the exit status.
  module Reporting
    CoverageLimits = Struct.new(:minimum_coverage, :minimum_coverage_by_file, :minimum_coverage_by_file_overrides,
                                :minimum_coverage_by_group, :maximum_coverage, :maximum_coverage_drop,
                                :maximum_missed, :maximum_missed_per_file, :maximum_missed_per_file_overrides,
                                :baseline, keyword_init: true)

    def at_exit_behavior
      return if pid != Process.pid
      return unless coverage_running? || result?

      # Read first: what follows may raise and rescue on its own.
      error_exit_status = exit_status_from_exception
      run_exit_tasks!(error_exit_status) unless superseded?
    ensure
      FastRspec::Batteries::SimpleCov::WorkerCoverage.discard
    end

    def run_exit_tasks!(error_exit_status = exit_status_from_exception)
      status = run_exit_tasks(error_exit_status)
      Kernel.exit(status) unless status == ExitCodes::SUCCESS
    end

    # Reports, and returns the status to exit with. The suite's own failure goes before a limit.
    def run_exit_tasks(error_exit_status = exit_status_from_exception)
      at_exit.call
      return report_previous_error(error_exit_status) if previous_error?(error_exit_status)

      ready_to_process_results? ? report_processing(process_result(result)) : ExitCodes::SUCCESS
    end

    def exit_status_from_exception
      error = $! # rubocop:disable Style/SpecialGlobalVars -- not worth loading English for
      return unless error

      error.is_a?(SystemExit) ? error.status : ExitCodes::EXCEPTION
    end

    def previous_error?(error_exit_status)
      ![nil, ExitCodes::SUCCESS].include?(error_exit_status)
    end

    def ready_to_process_results?
      merge_finalization_owner? && result? && (collating_result? || parallel_results_complete?)
    end

    # A failing run keeps the previous .last_run.json, so the drop is measured against the
    # last good one.
    def process_result(result)
      exit_status = result_exit_status(result)
      if exit_status == ExitCodes::SUCCESS
        write_last_run(result)
        History.record(result)
      end
      exit_status
    end

    def result_exit_status(result)
      limits = CoverageLimits.members.to_h { |name| [name, public_send(name)] }
      ExitCodes::ExitCodeHandling.call(result, coverage_limits: CoverageLimits.new(**limits))
    end

    def write_last_run(result)
      LastRun.write(result: result.coverage_statistics.transform_values { |stats| round_coverage(stats.percent) })
    end

    # Down, never up: 89.999 does not satisfy a minimum of 90.
    def round_coverage(coverage) = coverage.floor(2)

    private

    def report_previous_error(exit_status)
      if print_errors
        ExitCodes.print_error Color.colorize('Stopped processing SimpleCov as a previous error not related to ' \
                                             'SimpleCov has been detected', :yellow)
      end
      exit_status
    end

    def report_processing(exit_status)
      if exit_status.positive? && print_errors
        ExitCodes.print_error Color.colorize("SimpleCov failed with exit #{exit_status} due to a coverage " \
                                             'related error', :red)
      end
      exit_status
    end

    # A process that started coverage, ran no code of the project and then ran the tests in another
    # one (rake with a .simplecov) must not replace that one's report.
    def superseded?
      return false unless process_start_time && newer_report? && (result.nil? || result.files.empty?)

      if print_errors
        ExitCodes.print_error Color.colorize(
          'Skipping SimpleCov report — this process tracked no application code and a newer report already exists ' \
          "at #{coverage_path}. This usually means SimpleCov.start ran in a parent process (e.g. a Rakefile or " \
          "Rails' Bundler.require) that shelled out to the test runner. " \
          'See https://github.com/simplecov-ruby/simplecov/issues/581.', :yellow
        )
      end
      true
    end

    def newer_report?
      [LastRun.last_run_path, Formatter.stamp_path].any? do |path|
        File.exist?(path) && File.mtime(path) > process_start_time
      end
    end
  end
end
