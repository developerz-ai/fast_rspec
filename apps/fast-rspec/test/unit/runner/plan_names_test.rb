# frozen_string_literal: true

require 'test_helper'
require_relative '../rspec_core/support/command'
require_relative '../minitest/support/runs'

# What the parts of a divided suite call their plan: the same as long as they have the same one, and only then.
class PlanNamesTest < Minitest::Test
  include RSpecCore::Command

  EXAMPLES = "RSpec.describe('\u00fc', order: :random) { %w[a b].rotate(ENV['FIRST'].to_i).each { |n| it(n) {} } }"
  GROUPS = "%w[1 2 3].rotate(ENV['FIRST'].to_i).each { |n| RSpec.describe(n) { it('a') {}; it('b', :slow) {} } }"

  def plan(run) = run.err[/plan \h+/] || flunk(run.err + run.out)

  # The names in the log are positions: only what the examples are called tells that these are two plans.
  def test_the_order_of_examples_changes_the_name_and_the_locale_does_not
    plans = [%w[0 C], %w[0 C.UTF-8], %w[1 C.UTF-8]].map do |first, locale|
      plan(run_spec(EXAMPLES, env: { 'FAST_RSPEC_PARTITION' => '1/2', 'FIRST' => first, 'LC_ALL' => locale }))
    end

    assert_equal plans[0], plans[1]
    refute_equal plans[1], plans[2]
  end

  # Which of the two is `[1]` is another one for each machine, so one would run twice and the other not at all.
  def test_groups_with_the_same_name_that_change_places_change_the_name
    spec = "%w[a b].rotate(ENV['FIRST'].to_i).each { |n| RSpec.describe('same') { it(n) {} } }"
    plans = %w[0 1].map { |first| plan(run_spec(spec, env: { 'FAST_RSPEC_PARTITION' => '1/2', 'FIRST' => first })) }

    refute_equal(*plans)
  end

  # Neither what stands in for a name nor the formatter of names is asked before the suite runs.
  def test_no_code_of_the_project_runs
    run = run_spec(<<~RUBY, env: { 'FAST_RSPEC_PARTITION' => '1/2', 'FAST_RSPEC_WORKERS' => '1' })
      name = Object.new.tap { |object| def object.to_s = warn('asked') || 'x' }
      RSpec.configure { |c| c.format_docstrings { |text| warn('asked') || text } }
      RSpec.describe('a', order: :random) { it(name) {}; it(:b) {}; it {} }
      RSpec.configure { |c| c.before(:suite) { warn 'suite' } }
      warn 'loaded'
    RUBY

    assert_match(/^loaded\n(?!.*asked.*^suite$).*^suite$/m, run.err)
  end

  # Buildkite has the name of the machine in the path of the project.
  def test_the_directory_of_the_project_does_not_matter
    code = "%w[1 2 3].each { |n| describe(\"\#{__dir__}/\#{n}\") { it(__FILE__) {}; it(n) {} } }"
    plans = Array.new(2) { plan(MinitestRuns.suite(code, env: { 'FAST_RSPEC_PARTITION' => '1/2' })) }

    assert_equal plans[0], plans[1]
  end

  def test_the_directory_of_files_outside_of_the_project_does_not_matter
    plans = Array.new(2) do
      with_specs('app/x' => '', 'engine/a_spec.rb' => EXAMPLES) do |dir|
        plan(rspec("#{dir}/app", "#{dir}/engine/a_spec.rb", env: { 'FAST_RSPEC_PARTITION' => '1/2' }))
      end
    end

    assert_equal plans[0], plans[1]
  end

  # No machine can know what the others do. Where their logs come together it shows.
  def test_the_logs_of_parts_with_different_plans_are_refused
    assert_equal [0, ''], timings(%w[0 0])
    status, said = timings(%w[0 1])

    assert_equal 1, status
    assert_match(/these logs go by different plans, (\h+) and (?!\1)\h+\. /, said)
  end

  # As when a job runs the slow ones after the others. It has measured nothing, and leaves what they have.
  def test_a_run_with_some_of_the_examples_does_not_leave_its_plan
    assert_equal [0, ''], timings(%w[0 0], %w[1 1])
  end

  private

  # The exit code of `fast_rspec timings`, and what it complains about, after two parts that load the groups beginning
  # with these, and then two that run the slow examples only.
  def timings(firsts, slow = [])
    with_specs('a_spec.rb' => GROUPS, 'tmp/x' => '') do |dir|
      { [] => firsts, %w[--tag slow] => slow }.each do |options, parts|
        parts.each.with_index(1) do |first, number|
          rspec(dir, 'a_spec.rb', *options, env: { 'FAST_RSPEC_PARTITION' => "#{number}/2", 'FIRST' => first })
        end
      end
      logs = Dir.glob("#{dir}/tmp/fast_rspec/partition-*.log")
      status = nil
      _, err = capture_io { status = FastRspec::Runner::Timings.new(root: dir).update(logs) }
      [status, err]
    end
  end
end
