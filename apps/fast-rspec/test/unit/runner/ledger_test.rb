# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tmpdir'

# What it notes for `fast_rspec report`. What the next run goes by is in runtime_log_test.rb and warm_up_test.rb.
class LedgerTest < Minitest::Test
  Runner = FastRspec::Runner
  Log = Runner::RuntimeLog
  A = Runner::Group.new('a_spec.rb', '1')
  B = Runner::Group.new('b_spec.rb', '1')

  # Yields what adds a run to the log, of units that are [group, tests, seconds]. Without `workers` it is a serial one.
  # Returns the log as it is then.
  def in_project
    Dir.mktmpdir do |root|
      FileUtils.touch([A, B].map { |group| File.join(root, group.file) })
      Dir.mkdir(File.join(root, 'tmp'))
      yield ->(*units, **options) { log_after(root, units, **options) }
    end
  end

  def log_after(root, units, workers: nil, clashed: nil)
    sizes = units.each_with_object(Hash.new(0)) { |(group, tests), all| all[group] += tests }
    ledger = Runner::Ledger.new(Log.local(root), sizes, filtered: false, workers: workers || 1)
    ledger.record_setup(0.5) if workers
    units.each { |group, tests, seconds| ledger.add(group, tests, seconds, Runner::Notes.new) }
    ledger.clashed(A, clashed) if clashed
    ledger.save
    Log.local(root).tap(&:to_h) # reads it now
  end

  # Alone means that nothing ran beside it even at first.
  def test_how_often_a_group_has_clashed_and_how
    in_project do |run|
      logs = [nil, 'first', nil, 'second', 'third'].map { |failure| run.call([A, 1, 0.1], clashed: failure) }

      clashes = logs.map { |log| log[A].clashes&.to_a }

      assert_equal [nil, [1, 0, 'first'], [1, 0, 'first'], [1, 1, 'second'], [1, 2, 'third']], clashes
    end
  end

  # Of 12 s two workers have 6 each. The first run cannot have known that A takes longer, and a serial one has no
  # reason to divide it.
  def test_whether_a_group_came_apart_that_takes_more_than_a_share
    in_project do |run|
      one = [[A, 10, 10.0], [B, 1, 2.0]]
      parts = [[A, 5, 5.0], [B, 1, 2.0], [A, 5, 5.0]]
      logs = [[one], [one, 2], [one], [parts, 2]].map { |units, workers| run.call(*units, workers: workers) }

      whole = logs.map { |log| log[A].whole&.to_a }

      assert_equal [nil, [10.0, 10], [10.0, 10], [0.0, 0]], whole
      assert_nil logs.last[B].whole
    end
  end

  def test_what_is_known_of_a_group_does_not_outlive_a_change_of_its_tests
    in_project do |run|
      2.times { run.call([A, 10, 10.0], [B, 1, 2.0], workers: 2) }

      assert_nil run.call([A, 11, 10.0], [B, 1, 2.0])[A].whole
    end
  end

  def test_a_run_that_knew_none_of_its_groups
    in_project do |run|
      first = [[A], [A, B], [B]].map do |groups|
        run.call(*groups.map { |group| [group, 1, 0.1] }, workers: 2)[Runner::Ledger::SETUP].first_run
      end

      assert_equal [true, nil, nil], first
    end
  end

  # Each of these is off by less than a hundredth of a second, which alone is not worth a change.
  def test_many_times_that_are_a_little_off_are_not_kept_for_good
    groups = Array.new(200) { |n| Runner::Group.new("#{n}.rb", '1') }
    log = Log.new(nil)
    seconds = [0.008, 0.001, 0.0011].map do |each|
      ledger = Runner::Ledger.new(log, groups.to_h { |group| [group, 20] }, filtered: false, workers: 1)
      groups.each { |group| ledger.add(group, 20, each, Runner::Notes.new) }
      ledger.save
      log[groups.last].seconds
    end

    assert_equal [0.008, 0.001, 0.001], seconds
  end

  # `fast_rspec --failed` goes by it.
  def test_a_group_whose_worker_died_in_the_first_run_has_failed
    log = Log.new(nil)
    ledger = Runner::Ledger.new(log, { A => 3 }, filtered: false, workers: 2)
    ledger.lost(A)
    ledger.save

    assert_equal [true, 1], [log[A].failed, log[A].tests]
  end

  # A later version may have more to say.
  def test_lines_with_a_word_that_is_not_known_are_skipped
    Dir.mktmpdir do |root|
      path = File.join(root, 'runtime.log')
      File.write(path, "1.0\t3\t-\ta_spec.rb\t1\n\tcolour\tblue\n\t0.8\tx\n\twhole\t0.9\t2\n")
      entry = Log.new(path, root: root)[A]

      assert_equal [{ 'x' => 0.8 }, 2], [entry.slow, entry.whole.tests]
    end
  end

  def test_how_many_workers_there_could_be
    in_project { |run| assert_equal 3, run.call([A, 1, 0.1], workers: 3)[Runner::Ledger::SETUP].tests }
  end
end
