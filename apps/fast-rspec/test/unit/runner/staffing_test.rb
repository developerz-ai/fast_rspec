# frozen_string_literal: true

require 'test_helper'

class StaffingTest < Minitest::Test
  def wanted(seconds, tests, limit: 8) = FastRspec::Runner::Staffing.new(limit).wanted(seconds, tests)

  def test_as_many_workers_as_there_is_work_for
    assert_equal([1, 3, 8, 8], [0.01, 0.16, 1.0, 600.0].map { |seconds| wanted(seconds, 100) })
  end

  # Ten thousand tests of 100 microseconds: the parent could not report the results any faster.
  def test_no_more_than_the_parent_can_keep_up_with
    assert_equal 3, wanted(1.0, 10_000)
  end

  def test_work_of_a_moment_is_not_divided
    staffing = FastRspec::Runner::Staffing.new(8)

    work = [[0.2, 10], [0.4, 10], [0.8, 10_000], [1.2, 10_000]]

    assert_equal([false, true] * 2, work.map { |seconds, tests| staffing.worth_dividing?(seconds, tests) })
    refute staffing.worth_dividing?(0.4, 10, 0.2)
  end

  # Beside other workers trivial tests took up to twice as long as alone, and the log goes by that.
  def test_tests_that_are_as_short_as_their_report_are_not_divided_however_many
    staffing = FastRspec::Runner::Staffing.new(8)

    refute staffing.worth_dividing?(4.0, 40_000, 0.1)
    assert staffing.worth_dividing?(8.0, 40_000, 0.1)
    assert staffing.worth_dividing?(4.0, 4_000, 0.1)
  end

  def test_a_number_somebody_asked_for_is_not_reconsidered
    assert_equal 4, FastRspec::Runner::Staffing.new(4, all: true).wanted(0.001, 4)
  end

  def test_the_pace_follows_what_was_measured_and_what_is_late
    staffing = FastRspec::Runner::Staffing.new(8)

    before = [[[0.001, 10], [0.002, 0]], [[1.0, 10], [0.001, 10]]].map { |running| staffing.pace(running) }
    staffing.learn(0.5, 10)
    after = [[], [[1.0, 10]]].map { |running| staffing.pace(running) }

    assert_equal [0, 0.1, 0.05, 0.075], before + after
  end

  def test_a_worker_that_takes_long_to_boot_is_not_waited_for
    staffing = FastRspec::Runner::Staffing.new(8)

    assert_equal 8, staffing.wanted(staffing.pace([[0.2, 0]]) * 5, 5)
  end
end
