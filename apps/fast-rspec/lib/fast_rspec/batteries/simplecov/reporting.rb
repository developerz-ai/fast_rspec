# frozen_string_literal: true

module SimpleCov
  # What happens when the process ends: the report, the thresholds and the exit status.
  module Reporting
    CoverageLimits = Struct.new(:minimum_coverage, :minimum_coverage_by_file, :maximum_coverage_drop,
                                keyword_init: true)

    def at_exit_behavior
      return if pid != Process.pid

      run_exit_tasks! if running
    ensure
      FastRspec::Batteries::SimpleCov::WorkerCoverage.discard
    end

    def run_exit_tasks!
      # Read first: the at_exit block below may raise and rescue on its own.
      error_exit_status = exit_status_from_exception
      at_exit.call
      exit_and_report_previous_error(error_exit_status) if previous_error?(error_exit_status)
      process_results_and_report_error if ready_to_process_results?
    end

    def exit_status_from_exception
      error = $! # rubocop:disable Style/SpecialGlobalVars -- not worth loading English for
      return unless error

      error.is_a?(SystemExit) ? error.status : ExitCodes::EXCEPTION
    end

    def previous_error?(error_exit_status)
      error_exit_status && error_exit_status != ExitCodes::SUCCESS
    end

    def exit_and_report_previous_error(exit_status)
      if print_error_status
        warn 'Stopped processing SimpleCov as a previous error not related to SimpleCov has been detected'
      end
      Kernel.exit(exit_status)
    end

    def ready_to_process_results? = final_result_process? && result?

    def process_results_and_report_error
      exit_status = process_result(result)
      return unless exit_status.positive?

      warn "SimpleCov failed with exit #{exit_status} due to a coverage related error" if print_error_status
      Kernel.exit(exit_status)
    end

    # A failing run keeps the previous .last_run.json, so the drop is measured against the
    # last good one.
    def process_result(result)
      exit_status = result_exit_status(result)
      write_last_run(result) if exit_status == ExitCodes::SUCCESS
      exit_status
    end

    def result_exit_status(result)
      limits = CoverageLimits.new(minimum_coverage: minimum_coverage,
                                  minimum_coverage_by_file: minimum_coverage_by_file,
                                  maximum_coverage_drop: maximum_coverage_drop)
      ExitCodes::ExitCodeHandling.call(result, coverage_limits: limits)
    end

    def write_last_run(result)
      LastRun.write(result: result.coverage_statistics.transform_values { |stats| round_coverage(stats.percent) })
    end

    # Down, never up: 89.999 does not satisfy a minimum of 90.
    def round_coverage(coverage) = coverage.floor(2)
  end
end
