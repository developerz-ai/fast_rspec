# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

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
    ranges = Runner::Estimates.new(log).cut(group, names, 15.0)

    assert_equal [0..9, 10..19, 20..29, 30..39, 40..49, 50..79, 80..99], ranges
    assert_equal 1, looks
  end

  # A CI job that found no log has nobody who keeps the one it leaves.
  def test_whether_the_next_run_will_know
    before = ENV.fetch('CI', nil)
    known = Dir.mktmpdir do |root|
      Dir.mkdir("#{root}/tmp")
      nothing_yet = [nil, 'false', 'true'].map { |ci| what_the_next_run_knows(ci, root) }
      run = scheduler([unit('a', 1)], Runner::RuntimeLog.local(root))
      run.record(0, 1.0, Runner::Notes.new)
      run.save
      [*nothing_yet, what_the_next_run_knows('true', root)]
    end

    assert_equal [[true, nil], [true, nil], [false, 'tmp/fast_rspec'], [true, nil]], known
  ensure
    ENV['CI'] = before
  end

  def what_the_next_run_knows(in_ci, root)
    ENV['CI'] = in_ci
    run = scheduler([unit('a', 1)], Runner::RuntimeLog.local(root))
    [run.remembers?, run.directory_to_keep&.delete_prefix("#{root}/")]
  end

  def test_a_guess_is_not_passed_off_as_knowledge
    a = unit('a', 1)
    plan = scheduler([a, unit('b', 2)], log(a => 2.0))

    assert_equal [2.0, nil], [plan.seconds(0), plan.seconds(1)]
    assert_in_delta 6.0, plan.total
  end

  KNOWN = { 'spec/models/a.rb' => 0.1, 'spec/models/x/b.rb' => 0.2, 'spec/system/c.rb' => 9.0,
            'lib/d.rb' => 5.0 }.freeze

  # A system test says nothing about a model. In ones, as each unit has a single test.
  def test_a_new_group_is_expected_to_take_as_long_as_its_neighbours
    known = log(KNOWN.to_h { |file, seconds| [unit(file, 1, file: file), seconds] })
    new = %w[spec/system/n.rb spec/models/x/n.rb spec/models/n.rb spec/models/y/z/n.rb spec/modelsn/n.rb /gem/n.rb]
    plan = scheduler(new.map { |file| unit(file, 1, file: file) }, known)

    [9.0, 0.2, 0.15, 0.15, 3.1, 3.575].each_with_index { |cost, index| assert_in_delta cost, plan.cost(index) }
  end

  # As after all files have moved. Looking through all that is known for each took 16 s.
  def test_many_new_directories_beside_many_known_ones
    files = Array.new(6000) { |n| "#{n.odd? ? 'spec' : 'test'}/part#{n % 40}/of#{n}/a.rb" }
    known, new = files.partition { |file| file.start_with?('spec') }
    known = log(known.to_h { |file| [unit(file, 1, file: file), 0.5] })
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    assert_in_delta 1500.0, scheduler(new.map { |file| unit(file, 1, file: file) }, known).total
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
  end

  # The everyday case in development: a new file, run alone. The start of workers is no neighbour.
  def test_a_new_group_is_worth_workers_only_by_what_is_known_of_others
    new = Array.new(4) { |n| unit(n.to_s, 1, file: "spec/new#{n}.rb") }
    setup = { Unit.new('setup', %w[x], '.') => 0.01 }
    neighbour = unit('a', 1, file: 'spec/a.rb')
    pools = [{}, setup, { neighbour => 0.01 }, { neighbour => 1.0 }].map { |known| pool(new, log(known)) }

    assert_equal [Runner::ThreadPool, Runner::ThreadPool, Runner::SerialPool, Runner::ThreadPool], pools
  end

  # `rails test` measures the models, and then the system tests run for the first time.
  def test_a_new_directory_may_take_long
    known = log(unit('a', 100, file: 'test/models/a.rb') => 1.0)
    known.replace(Runner::Ledger::SETUP, Runner::RuntimeLog::Entry.new(10.0, 1, false, {}))
    many, few = [82, 6].map { |count| Array.new(count) { |n| unit(n.to_s, 1, file: "test/system/#{n}.rb") } }

    assert_equal [Runner::ThreadPool, Runner::SerialPool], [pool(many, known), pool(few, known)]

    many.each { |unit| known.record(unit.group, Runner::RuntimeLog::Entry.new(0.01, 1, false, {})) }

    assert_equal Runner::SerialPool, pool(many, known), 'now it is known'
  end

  # A look at the neighbours goes through all there is, which can be 10,000 files.
  def test_nobody_looks_at_the_neighbours_of_what_is_known
    known = log(unit('a', 2) => 1.0)
    known.define_singleton_method(:directories) { raise 'not needed' }

    assert_in_delta 1.0, scheduler([unit('a', 2)], known).cost(0)
  end

  # Otherwise one that was measured on a busy machine would keep it so for good.
  def test_a_long_setup_keeps_a_run_serial_but_not_forever
    units = Array.new(10) { |n| unit(n.to_s, 1) }
    known = log(units.to_h { |unit| [unit, 0.1] })
    known.replace(Runner::Ledger::SETUP, Runner::RuntimeLog::Entry.new(1.0, 1, false, {}))
    pools = Array.new(20) { Runner.pool_for(Driver.new(units), scheduler(units, known), configuration).class }

    assert_equal Runner::SerialPool, pools.first
    refute_equal Runner::SerialPool, pools.last
  end

  def pool(units, log) = Runner.pool_for(Driver.new(units), scheduler(units, log), configuration).class

  def configuration = Struct.new(:workers, :pool, :every_worker) { def workers_forced? = false }.new(8, :thread)

  def test_cuts_by_time_and_leaves_a_long_test_alone
    whole = unit('whole', 6)
    estimates = Runner::Estimates.new(log(whole => [14.0, false, { 'test_2' => 10.0 }]))

    assert_equal [0..1, 2..2, 3..4, 5..5], estimates.cut(whole.group, whole.tests, 2.0)
  end
end
