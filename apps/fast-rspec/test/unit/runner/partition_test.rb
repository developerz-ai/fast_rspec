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

  def log(seconds = {})
    Runner::RuntimeLog.new(nil).tap do |log|
      seconds.each { |group, time| log.record(group, Runner::RuntimeLog::Entry.new(time, SIZES[group], false, {})) }
    end
  end

  def parts(count, groups = GROUPS, log = self.log)
    stderr = $stderr
    $stderr = StringIO.new
    (1..count).map do |number|
      Runner::Partition.new("#{number}/#{count}").select(groups, log) { |group| [group, Array.new(SIZES[group], 'x')] }
    end
  ensure
    $stderr = stderr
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

  def test_what_is_no_part_of_anything
    assert_equal(%w[1/1 2/5], %w[1/1 2/5 0/5 6/5 2 a/b].select { |value| Runner::Partition.valid?(value) })
  end

  # `fail_if_no_examples` is about filters that match nothing, not about a machine without work.
  def test_rspec_runs_its_part_and_succeeds_without_one
    spec = <<~RUBY
      RSpec.configure { |c| c.fail_if_no_examples = true }
      3.times { |i| RSpec.describe("g\#{i}") { it('a') { warn "ran\#{i} \#{ENV.key?('FAST_RSPEC_PARTITION')}" } } }
    RUBY
    runs = (1..4).map { |n| run_spec(spec, env: { 'FAST_RSPEC_PARTITION' => "#{n}/4" }) }

    assert_equal [0], runs.map(&:status).uniq
    assert_equal ['ran0 false', 'ran1 false', 'ran2 false'], runs.flat_map { |run| run.err.scan(/^ran.*/) }.sort
    assert_includes runs.last.err, 'partition 4/4, 0 of 3'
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

  # The next run of each machine has to plan with the same log as this one.
  def test_the_log_stays_as_it_is
    spec = "2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.03 } } }"
    with_specs('a_spec.rb' => spec, 'tmp/x' => '') do |dir|
      rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_PARTITION' => '1/1' })

      refute_path_exists File.join(dir, 'tmp/fast_rspec/runtime.log')
      rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' })

      assert_path_exists File.join(dir, 'tmp/fast_rspec/runtime.log')
    end
  end
end
