# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/runner/report'

class ReportForecastTest < Minitest::Test
  Runner = FastRspec::Runner
  Entry = Runner::RuntimeLog::Entry
  Whole = Runner::RuntimeLog::Whole

  # That of the run that these tests are in.
  def setup = @workers = ENV.delete('FAST_RSPEC_WORKERS')
  def teardown = ENV['FAST_RSPEC_WORKERS'] = @workers

  # Groups by the seconds they take, each with ten tests or as many as `whole` says.
  def forecast(*entries, workers: 4, start: 0.0, warm_up: 0.0)
    entries = entries.map { |entry| entry.is_a?(Entry) ? entry : Entry.new(entry, 10, false, {}) }
    entries = entries.each_with_index.to_h { |entry, index| [Runner::Group.new("#{index}_spec.rb", '1'), entry] }
    setup = Entry.new(start, workers, false, { 'warming up' => warm_up })
    config = FastRspec::Configuration.new.tap { |one| one.limit_workers(workers) }
    Runner::Report::Forecast.new(entries, setup, config)
  end

  # Of so many tests in one part, out of ten.
  def stuck(seconds, tests = 10, of: seconds) = Entry.new(of, 10, false, {}, nil, Whole.new(seconds, tests))

  def test_equal_work_is_shared_by_all_workers
    assert_in_delta 10.0, forecast(*[1.0] * 40).seconds
  end

  def test_each_worker_starts_first_and_beside_the_others
    assert_in_delta 11.5, forecast(*[1.0] * 40, start: 1.0, warm_up: 0.5).seconds
  end

  def test_a_run_that_is_not_worth_workers_takes_as_long_as_its_work
    short = forecast(0.05, 0.05, start: 3.0, warm_up: 0.1)

    assert_predicate short, :in_one_process?
    assert_in_delta 0.2, short.seconds
  end

  def test_a_group_that_stays_whole_is_what_the_run_takes_at_least
    assert_in_delta 40.0, forecast(stuck(40.0), *[1.0] * 20).seconds
    assert_in_delta 15.0, forecast(40.0, *[1.0] * 20).seconds, 1.0
  end

  # The others are divided on.
  def test_a_part_of_a_group_can_be_what_stays_whole
    whole = forecast(stuck(30.0, 3, of: 40.0), *[1.0] * 20)

    assert_in_delta 30.0, whole.seconds
    assert_equal [3, 30.0], whole.longest.last.to_a.values_at(1, 0)
  end

  def test_a_single_test_is_never_divided
    entry = Entry.new(40.0, 10, false, { 'slow' => 31.0 })

    assert_in_delta 31.0, forecast(entry, *[1.0] * 20).seconds
  end

  def test_what_is_kept_apart_comes_last_and_in_a_worker_of_its_own
    apart = Entry.new(2.0, 10, false, {}, 3)

    assert_in_delta 10.0 + 1.0 + 4.0 + 1.0, forecast(*[1.0] * 40, apart, apart.dup, start: 1.0).seconds
  end
end
