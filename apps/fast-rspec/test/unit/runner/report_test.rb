# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/runner/failed_tests'
require 'fast_rspec/runner/report'
require 'fileutils'
require 'json'
require 'stringio'
require 'tmpdir'

class ReportTest < Minitest::Test
  Runner = FastRspec::Runner
  Log = Runner::RuntimeLog

  # That of the run that these tests are in.
  def setup = @workers = ENV.delete('FAST_RSPEC_WORKERS')
  def teardown = ENV['FAST_RSPEC_WORKERS'] = @workers

  # A project whose log has this below its first line. A bar stands for a tab, and so does a blank at the start.
  def in_project(log = nil)
    Dir.mktmpdir do |root|
      root = File.realpath(root)
      FileUtils.mkdir_p(File.join(root, 'tmp/fast_rspec'))
      %w[a_spec b_spec c_spec d_spec x_test].each { |name| FileUtils.touch(File.join(root, "#{name}.rb")) }
      File.write(File.join(root, 'tmp/fast_rspec/runtime.log'), log.gsub(' | ', "\t").gsub(/^ /, "\t")) if log
      yield root
    end
  end

  # The exit code, what it printed, and what it said on the side.
  def report(root, *arguments, env: {})
    out = StringIO.new
    status = nil
    _, said = capture_io { status = Runner::Report.new(root: root, out: out, env: env).run(arguments) }
    [status, out.string, said]
  end

  def figures(root) = JSON.parse(report(root, '--json')[1], symbolize_names: true)

  def even(files = %w[b_spec c_spec d_spec]) = files.map { |file| "1.0 | 10 | - | ./#{file}.rb | 1\n" }.join

  START = "0.5 | 4 | - | . | starting workers\n"

  def test_a_suite_in_which_all_is_well_is_one_line
    in_project("#{START}#{even}") do |root|
      status, text, said = report(root)

      assert_equal [0, 1, ''], [status, text.lines.size, said]
      assert_match(/\ARSpec: 30 tests in 3 groups, 3\.0 s of work\. .* about 1\.\d s on 4 workers\.\n\z/, text)
    end
  end

  def test_a_group_that_stays_whole
    in_project("#{START}#{even}20.0 | 10 | - | ./a_spec.rb | 1\n | whole | 20.0 | 10\n".gsub("\n | ", "\n ")) do |root|
      limit = figures(root)[:suites].first[:next_run][:limits].first

      assert_equal({ kind: 'group', name: 'a_spec.rb', file: 'a_spec.rb', tests: 10, seconds: 20.0 },
                   limit.except(:saves))
      assert_in_delta 13.0, limit[:saves], 1.5
      assert_match(/^  a_spec\.rb takes 20 s of these \d+ s on .*before\(:context\).* Split it, and/, report(root)[1])
    end
  end

  # To divide its group, or to have it stay whole, makes no difference then. Nor does it whether there are others in it.
  def test_a_single_test_that_takes_longer_than_a_share
    alone = "20.0 | 1 | - | ./a_spec.rb | 1\n 20.0 | ./a_spec.rb[1:1]\n"
    among = "20.5 | 10 | - | ./a_spec.rb | 1\n 20.0 | ./a_spec.rb[1:1]\n whole | 20.5 | 10\n"
    [alone, among].each do |group|
      in_project("#{START}#{even}#{group}") do |root|
        limit = figures(root)[:suites].first[:next_run][:limits].first

        assert_equal ['test', 'a_spec.rb[1:1]', 20.0], limit.values_at(:kind, :name, :seconds)
        assert_in_delta 18.5, limit[:saves], 1.0
      end
    end
  end

  # The first run has no times to go by, so nobody can tell yet.
  def test_a_group_that_no_run_has_tried_to_divide
    in_project("#{START}#{even}20.0 | 10 | - | ./a_spec.rb | 1\n") do |root|
      run = figures(root)[:suites].first[:next_run]

      assert_equal ['a_spec.rb', 'work'], [run[:at_worst][:name], run[:limits].first[:kind]]
      assert_in_delta 20.5, run[:at_worst][:seconds]
      assert_includes report(root)[1], 'Or 21 s if those of a_spec.rb have to stay together: no run has tried yet.'
    end
  end

  def test_a_slow_start_and_groups_that_run_alone
    log = "6.0 | 4 | - | . | starting workers\n#{even.gsub('1.0', '20.0')}3.0 | 10 | A3 | ./a_spec.rb | 1\n"
    in_project(log) do |root|
      limits = figures(root)[:suites].first[:next_run][:limits]

      assert_equal(%w[start apart], limits.map { |limit| limit[:kind] })
      assert_match(/^  Each worker needs 6\.0 s of these \d+ s until its first test is done/, report(root)[1])
      assert_match(/^  1 group that clashed before, alone and after all others: 3\.0 s\./, report(root)[1])
    end
  end

  def test_workers_that_take_longer_to_start_than_they_save
    in_project("6.0 | 4 | - | . | starting workers\n#{even.gsub('1.0', '2.0')}") do |root|
      run = figures(root)[:suites].first[:next_run]

      assert_equal [1, 6.0, 'start'], [run[:workers], run[:seconds], run[:limits].first[:kind]]
      assert_match(/^  The start of the workers took 6\.0 s .* at once it takes about 1\.\d s\.$/, report(root)[1])
    end
  end

  # By how they failed, and whether anything ran beside them.
  def test_what_to_do_about_groups_that_passed_only_alone # rubocop:disable Minitest/MultipleAssertions
    lines = { 'b_spec' => '1 | 0 | B binds: Address already in use', 'c_spec' => '2 | 1 | C: expected 1, got 2',
              'd_spec' => '1 | 0 | D: expected 1, got 2' }
    log = lines.map { |file, line| "1.0 | 10 | A3 | ./#{file}.rb | 1\n clashed | #{line}\n" }
    log << "1.0 | 10 | A17 | ./a_spec.rb | 1\n1.0 | 10 | A0 | x_test.rb | XTest\n clashed | 1 | 0 | x\n"
    in_project(log.join) do |root|
      clashes = figures(root)[:suites].map { |suite| suite[:clashes] }

      assert_equal([[['c_spec.rb', 'chance'], ['b_spec.rb', 'port'], ['d_spec.rb', 'shared'], ['a_spec.rb', nil]], []],
                   clashes.map { |all| all.map { |clash| clash.values_at(:name, :cause) } })
      text = report(root)[1]

      assert_includes text, 'c_spec.rb, 3 times, 1 of them with nothing beside it: C: expected 1, got 2. It failed with'
      assert_includes text, 'b_spec.rb, once: B binds: Address already in use. Give it a port'
      assert_includes text, "\n  a_spec.rb. Runs alone for 17 more runs.\n"
    end
  end

  def test_slow_tests_are_those_that_stand_out_from_their_group
    in_project("#{even}30.0 | 10 | - | ./a_spec.rb | 1\n 28.0 | ./a_spec.rb[1:2]\n 0.7 | ./a_spec.rb[1:1]\n") do |root|
      slowest = figures(root)[:suites].first[:slowest]

      assert_equal(['a_spec.rb[1:2]'], slowest.map { |slow| slow[:name] })
      assert_equal "fast_rspec './a_spec.rb[1:2]'", slowest.first[:run].delete_prefix('bundle exec ')
      assert_match(/^  28 s of 28 s  a_spec\.rb\[1:2\]$/, report(root)[1])
    end
  end

  # By how much, and how long it takes in all.
  def test_a_group_whose_tests_take_longer_than_most
    in_project("#{even}9.0 | 10 | - | ./a_spec.rb | 1\n") do |root|
      assert_match(/^  8\.0 s of 9\.0 s  a_spec\.rb, 10 tests$/, report(root)[1])
    end
  end

  # Those of the last run by name, and what is left marked of runs before.
  def test_what_failed # rubocop:disable Minitest/MultipleAssertions
    in_project("1.0 | 10 | F | ./a_spec.rb | 1\n1.0 | 10 | F | x_test.rb | XTest\n") do |root|
      failure = { name: 'A adds', file: './a_spec.rb', line: 7, error: "expected 3\ngot 4", run: ['./a_spec.rb[1:2]'] }
      Runner::FailedTests.save(:rspec, [failure], Log.local(root))
      status, text, = report(root)

      assert_equal 0, status
      assert_includes text, "\n  a_spec.rb:7  A adds\n    expected 3 got 4\n    "
      assert_match(%r{fast_rspec './a_spec\.rb\[1:2\]'$}, text)
      assert_match(/^  x_test\.rb  XTest\n    (bundle exec )?fast_rspec x_test\.rb$/, text)
      assert_equal([1, 0], figures(root)[:suites].map { |suite| suite[:failures] })
    end
  end

  # With one worker there is no log, but what failed is known.
  def test_failures_of_a_run_that_left_no_log
    in_project do |root|
      Runner::FailedTests.save(:minitest, [{ error: 'boom' }], Log.local(root))

      assert_equal "\nFailed the last time:\n  boom\n", report(root)[1]
    end
  end

  # A project that divides its suite goes by timings from the repository, and a developer's machine has kept the log.
  def test_a_ci_job_that_began_without_a_log
    in_project("#{START} first run\n#{even}") do |root|
      said = [{ 'CI' => 'true' }, { 'CI' => 'false' }, {}].map { |env| report(root, env: env).last }

      assert_match(%r{\Afast_rspec: the last run had no log .*/ci\.md#keep-what-a-run-has-learned$}, said[0])
      assert_equal [['', ''], true], [said.drop(1), figures(root)[:first_run]]
    end
  end

  def test_nothing_is_known_yet
    in_project do |root|
      status, text, said = report(root)

      assert_equal [1, ''], [status, text]
      assert_includes said, 'Run the suite once'
      assert_equal [0, FastRspec::Environment::USAGE], [report(root, '--github').first, report(root, '--jsno').first]
    end
  end
end
