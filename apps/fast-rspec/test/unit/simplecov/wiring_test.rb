# frozen_string_literal: true

require 'coverage'
require 'test_helper'
require 'fast_rspec/batteries/simplecov/wiring'
require_relative 'support/project'

class SimpleCovSwitchTest < Minitest::Test
  def test_applies_only_when_asked
    saved = ENV.fetch('FAST_RSPEC_COVERAGE', nil)
    answers = [nil, '', '0', 'false', '1', 'true'].map do |value|
      ENV['FAST_RSPEC_COVERAGE'] = value
      FastRspec::Batteries::SimpleCov::Wiring.applies?
    end

    assert_equal [false, false, false, false, true, true], answers
  ensure
    ENV['FAST_RSPEC_COVERAGE'] = saved
  end
end

class SimpleCovWiringTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include CoverageProject

  WIRE = <<~RUBY
    require 'fast_rspec'
    require 'fast_rspec/batteries/simplecov/wiring'
    2.times { FastRspec::Batteries::SimpleCov::Wiring.install! }
    require 'calculator'
  RUBY

  def test_covers_without_any_setup
    in_project('test/calculator_test.rb' => 'Calculator.new.sign(1)') do |run|
      result = run.call("#{WIRE} require './test/calculator_test'")

      assert_equal 0, result.status.exitstatus
      assert_equal ["#{result.dir}/lib/calculator.rb"], result.resultset.values.first['coverage'].keys
      assert_equal ['lines'], result.resultset.values.first['coverage'].values.first.keys
    end
  end

  # Suites that run with --warnings would show each one, with a backtrace.
  def test_loads_without_warnings
    in_project do |run|
      assert_empty run.call("require 'fast_rspec'; require 'simplecov'").err
      assert_empty run.call("require 'fast_rspec'", 'FAST_RSPEC_COVERAGE' => '1').err.lines.grep(/warning/)
    end
  end

  # The app is loaded already when the helper asks for branches.
  def test_the_users_own_start_decides
    in_project do |run|
      result = run.call(<<~RUBY)
        #{WIRE}
        p FastRspec::Batteries::SimpleCov::Wiring.configured_by_user?
        SimpleCov.start { command_name 'mine'; enable_coverage :branch }
        p FastRspec::Batteries::SimpleCov::Wiring.configured_by_user?
      RUBY

      assert_includes result.out, "false\ntrue\n"
      assert_equal 0, result.status.exitstatus
      next if RUBY_ENGINE == 'truffleruby'

      assert_equal %w[lines branches], result.resultset.fetch('mine')['coverage'].values.first.keys
    end
  end

  # The early start counts every run of a line. The report says what a run without it would.
  def test_oneshot_lines_after_an_early_start
    in_project do |run|
      result = run.call("#{WIRE} 2.times { Calculator.new.sign(1) }; " \
                        "SimpleCov.start { command_name 'mine'; enable_coverage :oneshot_line }")

      assert_equal [0, 1], hits(result)
    end
  end

  # Not where the project has started Coverage itself: there simplecov 1.3.2 reports its counts.
  def test_oneshot_lines_after_a_start_of_the_projects_own
    in_project do |run|
      result = run.call("require 'coverage'; Coverage.start(lines: true); #{WIRE} " \
                        '2.times { Calculator.new.sign(1) }; ' \
                        "SimpleCov.start { command_name 'mine'; enable_coverage :oneshot_line }")

      assert_equal [0, 1, 2], hits(result)
    end
  end

  def hits(result) = result.resultset.fetch('mine')['coverage'].values.first['lines'].compact.uniq.sort

  # Coverage already runs, so the helper's eval setting cannot take effect; it must not go unnoticed.
  def test_eval_asked_for_too_late_warns
    skip unless Coverage.supported?(:eval)

    in_project do |run|
      result = run.call("#{WIRE} SimpleCov.start { command_name 'mine'; enable_coverage_for_eval }")

      assert_includes result.err, 'eval is not measured'
      assert_equal 0, result.status.exitstatus
    end
  end
end
