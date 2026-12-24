# frozen_string_literal: true

require 'test_helper'
require 'stringio'
require_relative '../rspec_core/support/command'
require_relative '../minitest/support/runs'

class PartitionTest < Minitest::Test
  include RSpecCore::Command

  Runner = FastRspec::Runner
  GROUPS = (1..11).map { |n| Runner::Group.new("spec/#{n % 4}_spec.rb", n.to_s) }.freeze
  SIZES = GROUPS.to_h { |group| [group, 1 + (group.name.to_i % 5 * 3)] }.freeze
  TESTS = ->(group) { [group, (1..SIZES[group]).map(&:to_s)] }

  def log(seconds = {})
    Runner::RuntimeLog.new(nil).tap do |log|
      seconds.each { |group, time| log.record(group, Runner::RuntimeLog::Entry.new(time, SIZES[group], false, {})) }
    end
  end

  def parts(count, groups = GROUPS, log = self.log)
    parts = nil
    capture_io do
      parts = (1..count).map do |number|
        Runner::Partition.new("#{number}/#{count}").select(groups, log, &TESTS).map(&:first)
      end
    end
    parts
  end

  # Each machine loads and shuffles the suite on its own.
  def test_every_group_is_in_one_part_whatever_order_it_comes_in
    [1, 3, 5, 20].each do |count|
      expected = parts(count)

      assert_equal GROUPS.sort_by(&:name), expected.flatten.sort_by(&:name)
      assert_equal expected.map(&:to_set), parts(count, GROUPS.shuffle).map(&:to_set)
    end
  end

  def test_parts_are_balanced_by_tests_or_better_by_time
    tests = parts(3).map { |part| part.sum { |group| SIZES[group] } }
    slow = GROUPS.first
    times = GROUPS.to_h { |group| [group, group == slow ? 10.0 : 1.0] }

    assert_operator tests.max - tests.min, :<=, 3
    assert_includes parts(2, GROUPS, log(times)), [slow]
  end

  # Any suite: groups of any size in any order, of which some can be cut into chunks, which have to stay as
  # they are, and of some of which it is known how long they or their tests take.
  def test_every_test_runs_once_and_what_belongs_together_stays_so_whatever_the_suite
    random = Random.new(7)
    cut = 0
    200.times do
      suite = made_up_suite(random)
      parts = divide(suite, made_up_log(suite, random), random.rand(1..9), random)
      seen = parts.flat_map { |part| part.flat_map { |group, tests| tests || suite[group].flatten } }

      assert_equal suite.values.flatten.sort, seen.sort
      suite.each { |group, chunks| cut += 1 if stays_together?(group, chunks, parts) }
    end

    assert_operator cut, :>, 100
  end

  # Only what is more work than all else that a machine has to do. The names are Rails', of one object each.
  def test_only_a_long_group_is_cut_and_only_if_its_tests_have_the_same_names_everywhere
    times = GROUPS.to_h { |group| [group, 1.0] }
    names = ->(group) { [group, (10..29).map { |n| "test_#{n}#{' of #<A:0x000071d4>' if group == GROUPS[1]}" }] }
    chunks = ->(group) { names.call(group).last.zip }
    cut = [GROUPS[0], GROUPS[1]].map do |long|
      select('1/3', log(times.merge(long => 20.0)), chunks, &names).to_h.compact.keys
    end

    assert_equal [[GROUPS[0]], []], cut
  end

  # A slow test that nobody knew of would make its piece the longest part.
  def test_a_group_is_cut_by_the_time_that_its_tests_take
    log = log(GROUPS[0] => 10.0)
    log[GROUPS[0]].slow.update('4' => 6.0)
    chunks = ->(group) { TESTS.call(group).last.zip }
    parts = (1..2).map { |number| select("#{number}/2", log, chunks, groups: [GROUPS[0]], &TESTS).first.last }

    assert_equal [%w[1 2 3], %w[4]], parts.sort
  end

  # The same numbers, added up in another order, can differ in the last digit. With many groups that take
  # equally long that is enough for two machines to come to different plans.
  def test_the_plan_does_not_depend_on_the_seed_whatever_the_numbers
    random = Random.new(1)
    30.times do
      log = log(GROUPS.sample(8, random: random).to_h { |group| [group, random.rand(1..7) / 10.0] })
      GROUPS.each { |group| log[group]&.slow&.update('1' => 0.1, '2' => 0.2 / 3) }

      assert_equal(*Array.new(2) { shares(log, random) })
    end
  end

  def test_what_is_no_part_of_anything
    problems = %w[1/1 2/5 0/5 6/5 2 a/b].map { |value| Runner::Partition.resolve(value) { :problem } }

    assert_equal ['1/1', '2/5', *[:problem] * 4], problems
  end

  def test_the_share_of_a_part_is_known_at_the_start
    times = GROUPS.to_h { |group| [group, group == GROUPS.first ? 10.0 : 1.0] }
    said = [log(times), log].map do |log|
      capture_io { Runner::Partition.new('1/2').select(GROUPS, log, &TESTS) }.last
    end

    assert_match(%r{partition 1/2: \d+ of 74 tests, 10\.0 of 20\.0 s by earlier runs \(plan \h+, the same}, said.first)
    assert_match(%r{partition 1/2: \d+ of 74 tests, divided by their number, as there are no timings}, said.last)
  end

  def test_a_part_that_was_much_more_work_than_planned_says_so
    planned = GROUPS.to_h { |group| [group, 10.0] }
    outdated = { **planned.transform_values { 30.0 }, GROUPS.last => 300.0 }

    assert_includes review(planned, outdated), 'this part was 600 s of work, and only 330 s going by earlier runs. '
    assert_empty review({}, outdated)
  end

  # Not of a machine that takes three times as long for everything, of what is off by less than half, or
  # by a second.
  def test_a_plan_that_was_good_enough_is_not_worth_a_word
    planned = GROUPS.to_h { |group| [group, 10.0] }
    short = GROUPS.to_h { |group| [group, 0.1] }
    said = [[planned, planned.transform_values { 30.0 }], [planned, { **planned, GROUPS.last => 60.0 }],
            [short, { **short, GROUPS.last => 1.2 }]].map { |times| review(*times) }

    assert_equal ['', '', ''], said
  end

  # `fail_if_no_examples` is about filters that match nothing, not about a machine without work.
  def test_rspec_runs_its_part_and_succeeds_without_one
    spec = <<~RUBY
      require 'bundler'
      RSpec.configure { |c| c.fail_if_no_examples = true }
      def left = [ENV, Bundler.unbundled_env].any? { |env| env.key?('FAST_RSPEC_PARTITION') }
      3.times { |i| RSpec.describe("g\#{i}") { it('a') { warn "ran\#{i} \#{left}" } } }
    RUBY
    runs = (1..4).map { |n| run_spec(spec, env: { 'FAST_RSPEC_PARTITION' => "#{n}/4" }) }

    assert_equal [0], runs.map(&:status).uniq
    assert_equal ['ran0 false', 'ran1 false', 'ran2 false'], runs.flat_map { |run| run.err.scan(/^ran.*/) }.sort
    assert_includes runs.last.err, 'partition 4/4: 0 of 3 tests'
  end

  def test_minitest_runs_its_part_and_succeeds_without_one
    code = <<~RUBY
      3.times do |i|
        Object.const_set("A\#{i}", Class.new(Minitest::Test) { define_method(:test_a) { warn "ran\#{i}" } })
      end
    RUBY
    runs = [0, 2].product((1..4).to_a).map do |workers, n|
      MinitestRuns.suite(code, '-n', '/a/', workers: workers, env: { 'FAST_RSPEC_PARTITION' => "#{n}/4" })
    end

    assert_equal([true], runs.map(&:success?).uniq)
    assert_equal %w[ran0 ran0 ran1 ran1 ran2 ran2], runs.flat_map { |run| run.err.scan(/^ran\d/) }.sort
  end

  SLEEPERS = "4.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.6 if i == 3 } } }"

  # The next run of each machine has to plan with the same log as this one. What it measures it leaves in
  # a file of its own, which has nothing in it from a run of another plan.
  def test_the_log_stays_as_it_is
    old = "1.0\t1\t-\t./a_spec.rb\told\n"
    with_specs('a_spec.rb' => SLEEPERS, 'tmp/fast_rspec/partition-1-of-2.log' => old) do |dir|
      logs = run_parts(dir, 2)

      assert_equal %w[partition-1-of-2.log partition-2-of-2.log], Dir.children("#{dir}/tmp/fast_rspec").sort
      assert_equal [%w[1 2 3 4], 4], [logs.flatten.sort, logs.sum(&:size)]
      rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' })

      assert_path_exists File.join(dir, 'tmp/fast_rspec/runtime.log')
    end
  end

  # `fast_rspec` runs both suites of a project, one after the other.
  def test_two_suites_share_the_file_of_a_part
    test = "require 'minitest/autorun'\nclass ATest < Minitest::Test; def test_a = pass; end"
    with_specs('spec/a_spec.rb' => SLEEPERS, 'test/a_test.rb' => test, 'tmp/x' => '') do |dir|
      env = ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_PARTITION' => '1/1')
      Open3.capture2e(env, RbConfig.ruby, File.join(ROOT, 'exe/fast_rspec'), chdir: dir)
      groups = Runner::RuntimeLog.new("#{dir}/tmp/fast_rspec/partition-1-of-1.log").to_h.keys

      assert_equal ['1', '2', '3', '4', 'ATest', 'plan for spec, parts: 1', 'plan for test, parts: 1'],
                   groups.map(&:name).sort - [Runner::Ledger::SETUP.name]
    end
  end

  # The timings of a suite that no single machine ever runs as a whole, and each its part on a single core.
  def test_the_timings_of_all_parts_give_the_next_plan
    with_specs('a_spec.rb' => SLEEPERS, 'tmp/x' => '') do |dir|
      run_parts(dir, 2, workers: 1)
      capture_io { Runner::Timings.new(root: dir).update(Dir.glob("#{dir}/tmp/fast_rspec/partition-*.log")) }
      File.write("#{dir}/tmp/fast_rspec/runtime.log", "9.0\t1\t-\t./a_spec.rb\t1\n") # of one machine only

      assert_equal [%w[1 2 3], %w[4]], run_parts(dir, 2, workers: 1).sort
    end
  end

  private

  # The names of the groups that each part has measured.
  def run_parts(dir, count, workers: 2)
    (1..count).map do |number|
      run = rspec(dir, 'a_spec.rb',
                  env: { 'FAST_RSPEC_WORKERS' => workers.to_s, 'FAST_RSPEC_PARTITION' => "#{number}/#{count}" })

      assert_equal 0, run.status, run.err
      File.readlines("#{dir}/tmp/fast_rspec/partition-#{number}-of-#{count}.log", chomp: true)
          .grep(/^\d.*a_spec/).map { |line| line.split("\t").last }.sort
    end
  end

  def select(name, log, chunks, groups: GROUPS, &)
    parts = nil
    capture_io { parts = Runner::Partition.new(name).select(groups, log, chunks: chunks, &) }
    parts
  end

  # Lists of tests that stay together by group. Each name is unique, so that none can stand in for another.
  def made_up_suite(random)
    (1..random.rand(1..12)).to_h do |n|
      tests = (1..random.rand(1..40)).map { |test| "#{n}.#{test}" }
      [Runner::Group.new("spec/#{n % 3}_spec.rb", n.to_s), tests.slice_when { |_one, _next| random.rand < 0.7 }.to_a]
    end
  end

  # Nothing at all, or something about most of the groups, in ones that come out differently added up in
  # another order.
  def made_up_log(suite, random)
    Runner::RuntimeLog.new(nil).tap do |log|
      next if random.rand < 0.2

      suite.each do |group, chunks|
        tests = chunks.flatten
        slow = tests.sample(random.rand(0..3), random: random).to_h { |name| [name, random.rand(1..9) / 10.0] }
        seconds = slow.values.sum + (tests.size * random.rand(1..3) / 30.0)
        log.record(group, Runner::RuntimeLog::Entry.new(seconds, tests.size, false, slow)) if random.rand < 0.8
      end
    end
  end

  # As each machine does by itself, with the groups and tests in an order of its own. Groups with a single chunk
  # and every fifth of the others cannot be cut.
  def divide(suite, log, count, random)
    (1..count).map do |number|
      groups = suite.keys.shuffle(random: random)
      chunks = ->(group) { suite[group] unless (group.name.to_i % 5).zero? }
      select("#{number}/#{count}", log, chunks, groups: groups) do |group|
        [group, suite[group].flatten.shuffle(random: random)]
      end
    end
  end

  # Returns whether the group was cut at all.
  def stays_together?(group, chunks, parts)
    pieces = parts.filter_map { |part| part.to_h[group] }
    return false if pieces.empty?

    refute_equal 0, group.name.to_i % 5
    chunks.each { |chunk| assert_equal 1, pieces.count { |tests| tests.intersect?(chunk) }, chunk.inspect }
    true
  end

  # What each group and its tests, in random order, would take, by one of three machines.
  def shares(log, random)
    partition = Runner::Partition.new('1/3')
    capture_io do
      partition.select(GROUPS.shuffle(random: random), log) do |group|
        [group, TESTS.call(group).last.shuffle(random: random)]
      end
    end
    partition.instance_variable_get(:@mine).map { |item| [item.group, item.cost] }
  end

  # What is said after a run of everything that took so long, by a plan with other times.
  def review(planned, taken)
    partition = Runner::Partition.new('1/1')
    capture_io do
      partition.select(GROUPS, log(planned), &TESTS)
      partition.review(log(taken))
    end.last.lines.drop(1).join
  end
end
