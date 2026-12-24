# frozen_string_literal: true

require 'test_helper'
require 'shellwords'
require_relative 'support/command'

# Groups that are too long for one of several machines, or for one worker.
class RSpecCoreDividedGroupsTest < Minitest::Test
  include RSpecCore::Command

  # Each example says where it ran. Of the long group's children, one shares what `before(:context)` has set up.
  LONG = <<~RUBY
    RSpec.configure { |config| config.order = ENV.fetch('ORDER', 'random') }
    def ran(example) = warn("ran \#{Process.pid} \#{example.id}")
    RSpec.describe('long') do
      12.times { |n| it("own \#{n}") { |example| ran(example) } }
      context('nested') { 8.times { |n| it(n.to_s) { |example| ran(example) } } }
      context('shared') do
        before(:context) { warn "hook \#{Process.pid}" }
        8.times { |n| it(n.to_s) { |example| ran(example) } }
      end
    end
    3.times { |g| RSpec.describe("short \#{g}") { it('a') { |example| ran(example) } } }
  RUBY

  # The runs of all parts.
  def parts(count, workers: 1, **env)
    (1..count).map do |number|
      part = { 'FAST_RSPEC_WORKERS' => workers.to_s, 'FAST_RSPEC_PARTITION' => "#{number}/#{count}" }
      run_spec(LONG, env: part.merge(env))
    end
  end

  def ids(run) = run.err.scan(/^ran \d+ (\S+)$/).flatten

  def hooks(run) = run.err.scan(/^hook/).size

  # On a single core and with workers, which divide the pieces once more.
  def test_every_example_runs_in_one_part_and_context_hooks_see_all_of_theirs
    [1, 3].each do |workers|
      runs = parts(4, workers: workers)
      ran = runs.map { |run| ids(run) }

      assert_equal [31, 31, [0]], [ran.sum(&:size), ran.flatten.uniq.size, runs.map(&:status).uniq]
      assert_equal([[0, 0, 0, 8], 1], [ran.map { |ids| ids.grep(/\[1:14:/).size }.sort, runs.sum { |run| hooks(run) }])
      assert_operator(ran.count { |ids| ids.grep(/\[1:/).any? }, :>, 2)
    end
  end

  # Then an example may count on the one before it. Nested groups do so on no other.
  def test_examples_in_a_fixed_order_stay_together
    runs = parts(4, 'ORDER' => 'defined')
    own = runs.map { |run| ids(run).grep(/\[1:\d+\]/) }.reject(&:empty?)

    assert_equal 31, runs.flat_map { |run| ids(run) }.uniq.size
    assert_equal [(1..12).map { |n| "./a_spec.rb[1:#{n}]" }], own
  end

  FAILING = <<~RUBY
    RSpec.configure { |config| config.order = :random }
    RSpec.describe('long') do
      40.times { |n| it(n.to_s) { warn "ran \#{Process.pid}-\#{Thread.current.object_id} \#{n}"; sleep 0.01; expect(n).not_to eq(17) } }
    end
    RSpec.describe('short') { it('a') {} }
  RUBY

  # A group whose own examples and some of a nested group's run on the same worker, while the other is busy with
  # the first group.
  NESTED = <<~RUBY
    def ran(what) = warn("ran \#{Process.pid}-\#{Thread.current.object_id} \#{what}")
    RSpec.describe('busy', order: :defined) { it('a') { sleep 1.5 } }
    RSpec.describe('long', order: :random) do
      4.times { |n| it("own \#{n}") { ran(100 + n) } }
      describe('nested') { 30.times { |n| it("no. \#{n}") { ran(n); sleep 0.01; expect(n).not_to eq(17) } } }
    end
  RUBY

  # The id of the group with its own examples would bring in the nested ones that a filter has left out.
  def test_the_command_does_not_bring_back_nested_examples_that_were_left_out
    with_specs('a_spec.rb' => NESTED) do |dir|
      env = { 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_CONFIRM' => '0' }
      first = rspec(dir, 'a_spec.rb', '-e', 'busy', '-e', 'own', '-e', 'no. 1', '-e', 'no. 2', env: env)
      ran = ran_until_the_failure(first)

      assert_equal %w[100 101 102 103], ran.first(4).sort
      assert_equal ran, ran_until_the_failure(repeat(dir, first))
    end
  end

  # Runs the command that the run has printed.
  def repeat(dir, run)
    variables, arguments = run.out[/^Reproduce: (.*)$/, 1].split(' rspec ').map(&:shellsplit)
    rspec(dir, *arguments, env: variables.to_h { |pair| pair.split('=', 2) })
  end

  # What the worker with the failure, a process or a thread, had run when it came to that.
  def ran_until_the_failure(run)
    all = run.err.scan(/^ran (\S+) (\d+)$/)
    own = all.filter_map { |worker, n| n if worker == all.find { |_, other| other == '17' }.first }
    own.take(own.index('17') + 1)
  end

  # The slices of a worker are positions among the examples that the machine has of the group.
  def test_the_command_for_a_failure_in_a_divided_group_repeats_what_the_worker_ran
    checked = [nil, '1/2', '2/2'].count do |part|
      with_specs('a_spec.rb' => FAILING) do |dir|
        env = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_PARTITION' => part, 'FAST_RSPEC_CONFIRM' => '0' }
        first = rspec(dir, 'a_spec.rb', '--seed', '5', env: env)
        next if first.status.zero?

        assert_equal ran_until_the_failure(first), ran_until_the_failure(repeat(dir, first))
        true
      end
    end

    assert_equal 2, checked
  end
end
