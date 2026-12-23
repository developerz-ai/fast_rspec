# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

# The workers of parallel runners that are not ours. What each test expects is what simplecov 1.3.2 does.
class SimpleCovOtherRunnersTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include CoverageProject

  # Six of seven lines are covered when both workers count.
  SUITE = <<~RUBY
    require 'simplecov'
    SimpleCov.parallel_wait_timeout 1
    SimpleCov.command_name ENV.fetch('NAME') { "worker \#{ENV['TEST_ENV_NUMBER']}" }
    SimpleCov.start { minimum_coverage 90 }
    require 'calculator'
    Calculator.new.sign(ENV['TEST_ENV_NUMBER'] == '2' ? -1 : 1)
  RUBY
  WORKERS = { 'PARALLEL_TEST_GROUPS' => '2', 'SIMPLECOV_RUN_ID' => 'run' }.freeze
  COUNT = 'print SimpleCov::ResultMerger.workers_seen'
  INCOMPLETE = 'Only 1 of 2 parallel-test workers reported within 1s'

  # The second worker is done before the first one starts, which waits, reports and is judged.
  def in_two_workers(environment = WORKERS)
    in_project do |run|
      yield(*%w[2 1].map { |number| run.call(SUITE, environment.merge('TEST_ENV_NUMBER' => number)) })
    end
  end

  # An entry has the id of the worker that stored last, so the first one waits for a second in vain. Their
  # coverage is added up all the same, but not judged. A command name for each worker avoids that.
  def test_workers_with_one_command_name_count_as_one
    in_two_workers(WORKERS.merge('NAME' => 'suite')) do |_second, first|
      assert_includes first.err, INCOMPLETE
      assert_includes first.err, "generated for suite to coverage/index.html\nLine coverage: 6 / 7"
      assert_equal ['1', 0], [first.resultset.dig('suite', 'worker_id'), first.status.exitstatus]
    end
  end

  # Without SIMPLECOV_RUN_ID the run is known by the process that started its workers, which may have started
  # an earlier run as well. So a worker that was done before the first one began is reported, not waited for.
  def test_without_a_run_id_a_worker_that_was_done_early_does_not_count
    in_two_workers('PARALLEL_TEST_GROUPS' => '2') do |_second, first|
      assert_includes first.err, INCOMPLETE
      assert_includes first.err, "generated for worker 1, worker 2 to coverage/index.html\nLine coverage: 6 / 7"
      assert_equal 0, first.status.exitstatus
    end
  end

  # TEST_ENV_NUMBER alone makes a worker, and only '' and '1' the one that reports.
  def test_any_other_number_leaves_the_report_to_the_first
    in_project do |run|
      other, first = %w[_sys 1].map { |number| run.call(SUITE, 'TEST_ENV_NUMBER' => number) }

      assert_equal ['', 0], [other.err, other.status.exitstatus]
      assert_includes first.err, 'generated for worker 1, worker _sys to'
    end
  end

  def test_a_number_of_workers_that_is_none_is_one
    in_project do |run|
      result = run.call(SUITE, 'TEST_ENV_NUMBER' => '', 'PARALLEL_TEST_GROUPS' => '2 groups')

      refute_includes result.err, 'parallel-test workers reported'
      assert_equal 2, result.status.exitstatus
    end
  end

  # parallel_tests knows when all have ended. Whoever has stored nothing by then had no tests to run, and what
  # the others stored is judged. A runner that cannot say is given time.
  def test_fewer_results_than_workers_are_all_once_the_runner_says_so
    parallel_tests = 'module ParallelTests; def self.first_process? = true; ' \
                     "def self.wait_for_other_processes_to_finish = nil; end\n"
    workers = { 'TEST_ENV_NUMBER' => '', 'PARALLEL_TEST_GROUPS' => '2' }
    in_project do |run|
      known = run.call(parallel_tests + SUITE.sub('timeout 1', 'timeout 60'),
                       workers.merge('PARALLEL_PID_FILE' => 'pids'))
      unknown = run.call(parallel_tests + SUITE, workers)

      assert_equal([2, 0], [known, unknown].map { |result| result.status.exitstatus })
      refute_includes known.err, 'parallel-test workers reported'
      assert_includes unknown.err, INCOMPLETE
    end
  end

  # A run that finds these results of others in the file, stored since it began.
  def in_a_run_with(entries, code)
    in_project do |run, dir|
      path = "#{dir}/lib/calculator.rb"
      stored = entries.transform_values do |ids|
        { 'coverage' => { path => { 'lines' => [1, 1] } }, 'timestamp' => 100.5, **ids }
      end
      own = { 'coverage' => { path => { 'lines' => [1, 0] } }, 'timestamp' => 101.0, 'run_id' => 'run' }
      yield run.call(<<~RUBY, WORKERS.merge('TEST_ENV_NUMBER' => ''))
        require 'simplecov'
        SimpleCov.process_start_time = Time.at(100)
        SimpleCov.coverage_path 'coverage'
        File.write('coverage/.resultset.json', #{JSON.generate(stored).inspect})
        own = JSON.parse(#{JSON.generate(own).inspect})
        #{code}
      RUBY
    end
  end

  # A Rake task that measures and runs the tests in a process of its own: that one has another run id, and its
  # coverage must not be lost. (simplecov's issue 581)
  def test_what_another_process_has_stored_meanwhile_is_added_to
    store = "SimpleCov::ResultMerger.store_result('suite' => own)"

    in_a_run_with({ 'suite' => { 'run_id' => 'another' } }, store) do |result|
      assert_equal [2, 1], result.resultset.dig('suite', 'coverage').values.first['lines'], result.err
    end
  end

  # But it is no worker of this run, so the wait for those goes on.
  def test_another_run_that_stores_meanwhile_does_not_count
    in_a_run_with({ 'other' => { 'run_id' => 'another', 'worker_id' => '2' } }, COUNT) do |result|
      assert_equal '0', result.out, result.err
    end
  end

  # One name may be another worker's number.
  def test_a_result_without_a_worker_id_counts_by_its_name
    entries = { '1' => { 'run_id' => 'run' }, 'b' => { 'worker_id' => '', 'timestamp' => 100.0 },
                'c' => { 'run_id' => 'run', 'worker_id' => '1' } }

    in_a_run_with(entries, COUNT) do |result|
      assert_equal '3', result.out, result.err
    end
  end
end
