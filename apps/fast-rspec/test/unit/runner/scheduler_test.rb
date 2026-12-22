# frozen_string_literal: true

require 'test_helper'

class SchedulerTest < Minitest::Test
  Runner = FastRspec::Runner

  # A group of its own unless `file` says otherwise.
  Unit = Struct.new(:id, :tests, :file, :failed) do
    def group = Runner::Group.new(file || "#{id}.rb", '1')
  end

  class Driver
    attr_reader :units

    def initialize(units) = @units = units
    def group(unit) = unit.group
    def weight(unit) = unit.tests.size
    def tests(unit) = unit.tests
    def filtered? = false
    def failed_before?(unit) = unit.failed
  end

  def unit(id, size, file: nil, failed: false) = Unit.new(id, Array.new(size) { |n| "test_#{n}" }, file, failed)

  def log(entries = {})
    Runner::RuntimeLog.new(nil).tap do |log|
      entries.each do |unit, (seconds, *rest)|
        failed, slow = rest
        log.record(unit.group, Runner::RuntimeLog::Entry.new(seconds, unit.tests.size, failed || false, slow || {}))
      end
    end
  end

  def scheduler(units, log) = Runner::Scheduler.new(Driver.new(units), log)

  def test_unknown_units_are_scaled_against_known_ones
    a = unit('a', 10)
    c = unit('c', 10)

    # A test takes 0.15 s on average.
    plan = scheduler([a, unit('b', 30), c], log(a => 1.0, c => 2.0))

    [1.0, 4.5, 2.0].each_with_index { |cost, index| assert_in_delta cost, plan.cost(index) }
  end

  def test_what_failed_last_time
    units = [unit('a', 1), unit('b', 1), unit('c', 1, failed: true), unit('d', 1)]
    known = log(units[0] => 9.0, units[1] => [0.1, true], units[2] => 0.2)

    plan = scheduler(units, known)

    assert_equal([1, 2], (0..3).select { |index| plan.failed?(index) })
    plan.lost(0)
    plan.save

    refute plan.failed?(0), 'that is this time'
  end

  def test_parts_of_a_group_are_worth_what_their_tests_take
    whole = unit('whole', 4, file: 'f.rb')
    slow = Unit.new('slow', %w[test_3], 'f.rb')
    fast = Unit.new('fast', %w[test_0 test_1 test_2], 'f.rb')
    plan = scheduler([fast, slow], log(whole => [10.0, false, { 'test_3' => 9.4 }]))

    assert_in_delta 9.4, plan.seconds(1)
    assert_in_delta 0.6, plan.seconds(0)
  end

  # The others share what the slow ones leave, which takes a look at all of them.
  def test_what_a_test_usually_takes_is_found_out_once
    names = Array.new(100) { |n| "test_#{n}" }
    entry = Runner::RuntimeLog::Entry.new(100.0, 100, false, names.first(50).to_h { |name| [name, 1.5] })
    looks = 0
    entry.define_singleton_method(:usual) { super().tap { looks += 1 } }
    group = Runner::Group.new('f.rb', '1')
    log = Runner::RuntimeLog.new(nil).tap { |all| all.record(group, entry) }
    ranges = Runner::Estimates.new(log, [group]).cut(group, names, 15.0)

    assert_equal [0..9, 10..19, 20..29, 30..39, 40..49, 50..79, 80..99], ranges
    assert_equal 1, looks
  end

  def test_a_guess_is_not_passed_off_as_knowledge
    a = unit('a', 1)
    plan = scheduler([a, unit('b', 2)], log(a => 2.0))

    refute_predicate plan, :measured?
    assert_equal [2.0, nil], [plan.seconds(0), plan.seconds(1)]
    assert_in_delta 6.0, plan.total
  end

  # Otherwise one that was measured on a busy machine would keep it so for good.
  def test_a_long_setup_keeps_a_run_serial_but_not_forever
    units = Array.new(10) { |n| unit(n.to_s, 1) }
    known = log(units.to_h { |unit| [unit, 0.1] })
    known.replace(Runner::Ledger::SETUP, Runner::RuntimeLog::Entry.new(1.0, 1, false, {}))
    pools = Array.new(12) { Runner.pool_for(Driver.new(units), scheduler(units, known), configuration).class }

    assert_equal Runner::SerialPool, pools.first
    refute_equal Runner::SerialPool, pools.last
  end

  def configuration = Struct.new(:workers, :pool) { def workers_forced? = false }.new(8, :thread)

  def test_cuts_by_time_and_leaves_a_long_test_alone
    whole = unit('whole', 6)
    estimates = Runner::Estimates.new(log(whole => [14.0, false, { 'test_2' => 10.0 }]), [whole.group])

    assert_equal [0..1, 2..2, 3..4, 5..5], estimates.cut(whole.group, whole.tests, 2.0)
  end
end
