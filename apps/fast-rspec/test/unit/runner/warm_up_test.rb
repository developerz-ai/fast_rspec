# frozen_string_literal: true

require 'test_helper'

# The first test of a process also loads what all others use.
class WarmUpTest < Minitest::Test
  Runner = FastRspec::Runner

  # What the log has after the units ran, each a group with the seconds of its tests; `opens` of them were the
  # first of their worker.
  def logged(units, opens:, log: Runner::RuntimeLog.new(nil), factor: 1)
    groups = units.each_index.map { |index| Runner::Group.new("#{index}.rb", '1') }
    ledger = Runner::Ledger.new(log, groups.zip(units.map(&:size)).to_h, filtered: false)
    ledger.record_setup(0.5)
    units.each_with_index do |tests, index|
      notes = Runner::Notes.new(first: index < opens)
      tests.each_with_index { |seconds, number| notes.took("test_#{number}", seconds) }
      ledger.add(groups[index], tests.size, tests.sum * factor, notes)
    end
    ledger.save
    groups.map { |group| log[group] }
  end

  def seconds(...) = logged(...).map { |entry| entry.seconds.round(3) }

  def test_it_is_not_the_first_tests_own_time
    assert_equal [0.3, 0.3, 0.4], seconds([[0.7, 0.1, 0.1], [0.7, 0.1, 0.1], [0.1] * 4], opens: 2)
  end

  def test_what_is_typical_is_deducted_from_a_slow_one
    # The second takes 5 s by itself. Half a second is what the others took longer.
    entries = logged([[0.6, 0.1], [5.6, 0.1], [0.6, 0.1]], opens: 3)

    assert_in_delta 5.2, entries[1].seconds
    assert_in_delta 5.1, entries[1].slow['test_0']
  end

  def test_units_of_one_test_are_compared_with_all_others
    assert_equal [0.1, 0.1, 0.3], seconds([[0.6], [0.6], [0.1] * 3], opens: 2)
    assert_equal [0.6, 0.6], seconds([[0.6], [0.6]], opens: 2), 'nothing to compare them with'
  end

  # In a run on one process it may be the test.
  def test_a_single_process_goes_by_what_was_typical_before
    log = Runner::RuntimeLog.new(nil)

    assert_equal [1.1], seconds([[1.0, 0.1]], opens: 1, log: log)
    seconds([[0.6, 0.1], [0.6, 0.1]], opens: 2, log: log)

    assert_equal [0.6], seconds([[1.0, 0.1]], opens: 1, log: log)
    assert_in_delta 0.5, log[Runner::Ledger::SETUP].slow.fetch('warming up')
  end

  # The clock of a test runs on while others have the CPU; a unit's does not.
  def test_a_busy_machine
    logged([[0.55, 0.05], [0.55, 0.05]], opens: 2, factor: 0.5).each { |entry| assert_in_delta 0.05, entry.seconds }
    entry = logged([[0.8, 0.4, 0.4]], opens: 0, factor: 0.25).first

    assert_in_delta 0.4, entry.seconds
    assert_in_delta 0.4, entry.slow.values.sum, 0.001, 'as much as all of them took'
  end
end
