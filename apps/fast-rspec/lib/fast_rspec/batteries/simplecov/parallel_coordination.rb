# frozen_string_literal: true

require 'fast_rspec/clock'

module SimpleCov
  # The workers of someone else's parallel runner: one of them reports for all.
  module ParallelCoordination
    # How long the number of stored results must stand still once the runner says all are done.
    SETTLED = 0.5
    private_constant :SETTLED

    def final_result_process?
      adapter = ParallelAdapters.current
      adapter ? adapter.first_worker? : !forked_subprocess?
    end

    def wait_for_other_processes
      adapter = ParallelAdapters.current
      return unless adapter && final_result_process?

      adapter.wait_for_siblings
      @parallel_results_complete = await_results(adapter.expected_worker_count, adapter.native_wait?)
    end

    # False when a worker's result did not come in time: limits would judge half a run.
    def parallel_results_complete? = @parallel_results_complete != false

    private

    def await_results(expected, runner_done)
      return true unless expected > 1

      started = settled_since = now
      seen = 0
      loop do
        count = ResultMerger.workers_seen
        return true if count >= expected

        settled_since = now if count > seen
        seen = count
        return true if runner_done && seen.positive? && now - settled_since >= SETTLED
        break if now - started > parallel_wait_timeout

        sleep 0.1
      end
      warn_about_incomplete_results(seen, expected)
      false
    end

    def now = FastRspec::Clock.now

    def warn_about_incomplete_results(seen, expected)
      return unless print_errors

      warn Color.colorize("Only #{seen} of #{expected} parallel-test workers reported within " \
                          "#{parallel_wait_timeout}s, so coverage totals are partial and minimum / maximum " \
                          'coverage checks are skipped for this run. Increase SimpleCov.parallel_wait_timeout ' \
                          'if a worker routinely needs longer.', :yellow)
    end
  end
end
