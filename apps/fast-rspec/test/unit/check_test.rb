# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'timeout'
require 'tmpdir'
require_relative 'support/script_files'

# bin/check against stubbed tools: which stages run, and that no failure is lost.
class CheckTest < Minitest::Test
  include ScriptFiles

  parallelize_me! # each test runs the script in a process of its own

  BIN = File.expand_path('../../../../bin', __dir__).freeze
  LINT = ['exec rubocop --parallel', 'scripts', 'public-tree'].freeze
  FAST = [*LINT, 'exec rake test'].freeze
  CODE = [*FAST, 'exec rake smoke'].freeze
  COMMAND_LINE = 'command_line/run'
  MINITEST5 = 'command_line/run test/integration/command_line/minitest_test.rb'
  EXTRAS = ['exec rake test:oracles', 'exec rake test:apps', COMMAND_LINE, MINITEST5, 'integration'].freeze
  STAGE_NAMES = { 'exec rubocop --parallel' => 'lint', 'scripts' => 'scripts', 'public-tree' => 'public-tree',
                  'exec rake test' => 'unit', 'exec rake smoke' => 'smoke',
                  'exec rake test:oracles' => 'oracles', 'exec rake test:apps' => 'apps',
                  COMMAND_LINE => 'command-line', MINITEST5 => 'command-line-minitest-5',
                  'integration' => 'integration' }.freeze
  TALLY = '1 runs, 0 skips'
  CHANGED = <<~SH
    case "${1-}" in
      --unit-tests) echo "$CHECK_UNIT_TESTS${2:+ since $2}"; [ "$CHECK_UNIT_TESTS" != unknown ] ;;
      *) echo "code=$CHECK_CODE" ;;
    esac
  SH

  def test_code_change_runs_every_required_stage
    assert_green CODE, run_check
  end

  def test_docs_only_change_runs_lint_alone
    assert_green LINT, run_check(code: false)
  end

  def test_fast_runs_the_unit_tests_that_name_the_change
    result = run_check('fast', unit_tests: 'test/unit/a_test.rb test/unit/b_test.rb')

    assert_green [*LINT, 'test/unit/a_test.rb test/unit/b_test.rb exec rake test'], result
    assert_includes result[1], "unit: 2 of 3 test files name what changed; bin/check runs all\n"
  end

  def test_fast_runs_none_when_none_names_the_change_and_all_when_it_cannot_tell
    assert_green LINT, run_check('fast', unit_tests: '')
    assert_green FAST, run_check('fast', unit_tests: 'all')
    assert_green FAST, run_check('fast', unit_tests: 'unknown')
  end

  def test_fast_compares_with_the_commit_it_is_given
    assert_green [*LINT, 'a_test.rb since HEAD exec rake test'], run_check('fast', 'HEAD', unit_tests: 'a_test.rb')
  end

  def test_full_adds_oracles_apps_and_command_lines_even_without_a_change
    assert_green CODE + EXTRAS, run_check('full', code: false)
  end

  def test_each_failure_is_reported_and_the_other_stages_still_run
    [%w[scripts], CODE + EXTRAS].each do |failing|
      commands, output, status = run_check('full', failing: failing)

      assert_equal [(CODE + EXTRAS).sort, 1], [commands.sort, status.exitstatus]
      assert_includes output, "✗ failed: #{failing.map { |command| STAGE_NAMES.fetch(command) }.join(' ')}\n"
      failing.each do |command|
        assert_includes output, "    output of #{command}\n    #{TALLY}\n  again: bin/check #{STAGE_NAMES[command]}\n"
      end
    end
  end

  # What repeats a stage that failed.
  def test_each_stage_runs_alone_by_its_name
    STAGE_NAMES.each { |command, name| assert_green [command], run_check(name, code: false) }
  end

  def test_lint_takes_files_as_seen_from_the_gem_or_the_repository
    assert_green ['exec rubocop --force-exclusion test/unit/a_test.rb test/unit/b_test.rb'],
                 run_check('lint', 'test/unit/a_test.rb', 'apps/fast-rspec/test/unit/b_test.rb')
    commands, output, status = run_check('lint', 'test/unit/missing_test.rb')

    assert_equal [[], 66], [commands, status.exitstatus]
    assert_includes output, 'no test/unit/missing_test.rb in apps/fast-rspec'
  end

  # Skipped tests must not hide behind a tick.
  def test_what_a_suite_counted_stands_beside_its_tick
    _commands, output, _status = run_check('fast')

    assert_includes output.gsub(/\(\d+s\)/, '(0s)'), "✓ unit (0s): #{TALLY}\n"
  end

  # Slow, or stuck? Until then a stage has shown nothing. A backtrace would look like a failure.
  def test_a_long_stage_says_what_it_is_doing
    _commands, output, status = run_check('fast', slow: 'exec rake test')

    assert_match(/^… unit, \d+s so far: #{TALLY}\n(?:… .*\n)*✓ /o, output)
    refute_includes output, 'Terminated'
    assert_equal 0, status.exitstatus
  end

  # Those that do not heed the signal as well.
  def test_a_check_that_is_told_to_stop_takes_its_stages_along
    ["trap 'echo cleaned > cleaned; exit' TERM", "trap '' TERM"].each do |heeds|
      Dir.mktmpdir('check-test-') do |root|
        fixture(root)
        script(root, 'stubs/bundle', "#{heeds}\necho $$ > \"$HOME/$3\"\nwhile :; do sleep 0.1; done\n")
        output, status = stopped(root)

        assert_path_exists "#{root}/test", "no unit tests before the end, which was #{status}:\n#{output}"
        assert_equal [130, heeds.include?('cleaned')], [status.exitstatus, !Dir["#{root}/**/cleaned"].empty?], output
        stage = Integer(File.read("#{root}/test"))
        # One that was killed is there until the system has cleared it away.
        assert_raises(Errno::ESRCH, heeds) { 100.times { Process.kill(0, stage) && sleep(0.05) } }
      end
    end
  end

  def test_unknown_mode_is_a_usage_error_that_shows_the_commands
    commands, output, status = run_check('ful')

    assert_equal [[], 64], [commands, status.exitstatus]
    assert_equal output, run_check('--help')[1]
    assert_match(/^  bin.setup .*\n(?:  .*\n)*  bin.stop .*\n\z/, output)
  end

  # A fresh clone, where Bundler would answer with a page of backtrace.
  def test_without_gems_it_says_what_to_do
    commands, output, status = run_check { |root| FileUtils.rm_r("#{root}/tmp/bundle") }

    assert_equal [[], "check: the gems are missing. Run bin/setup first\n", 75], [commands, output, status.exitstatus]
  end

  private

  # Its output and status, when it is told to while its unit tests run.
  def stopped(root)
    env = environment(root).merge('STAGES_GRACE' => '1')
    Open3.popen2e(env, 'bash', "#{root}/bin/check", 'fast', chdir: root, unsetenv_others: true) do |_in, out, check|
      1_500.times { File.size?("#{root}/test") || !check.alive? ? break : sleep(0.02) }
      Process.kill('TERM', check.pid) if check.alive?
      return [Timeout.timeout(20) { out.read }, check.value]
    end
  end

  def assert_green(expected, result)
    commands, output, status = result

    assert_equal expected.sort, commands.sort
    assert_equal 0, status.exitstatus
    assert_includes output, '✓ all green'
  end

  def run_check(*, code: true, unit_tests: 'all', failing: [], slow: '')
    Dir.mktmpdir('check-test-') do |root|
      fixture(root)
      yield root if block_given?
      env = environment(root, 'CHECK_CODE' => code.to_s, 'CHECK_UNIT_TESTS' => unit_tests,
                              'CHECK_FAIL' => failing.join('|'), 'CHECK_SLOW' => slow)
      log = env.fetch('CHECK_LOG')
      output, status = Open3.capture2e(env, 'bash', "#{root}/bin/check", *, chdir: root, unsetenv_others: true)
      [File.exist?(log) ? File.readlines(log, chomp: true) : [], output, status]
    end
  end

  def environment(root, **)
    { 'PATH' => "#{root}/stubs:/usr/bin:/bin", 'HOME' => root, 'TMPDIR' => root,
      'CHECK_LOG' => File.join(root, 'commands.log'), 'CHECK_UNIT_TESTS' => 'all',
      'CHECK_FAIL' => '', 'CHECK_SLOW' => '', 'STAGES_REPORT_SECONDS' => '0.5', 'FAST_RSPEC_DEV_LIMITS' => 'off', ** }
  end

  def fixture(root)
    directories = %w[bin/support stubs tmp/bundle/lib apps/fast-rspec/test/integration/command_line
                     apps/fast-rspec/test/unit]
    FileUtils.mkdir_p(directories.map { |dir| File.join(root, dir) })
    FileUtils.touch(%w[a b c].map { |name| "#{root}/apps/fast-rspec/test/unit/#{name}_test.rb" })
    FileUtils.cp(File.join(BIN, 'check'), File.join(root, 'bin'))
    FileUtils.cp(Dir[File.join(BIN, 'support/*.sh')], File.join(root, 'bin/support'))
    logged = <<~SH
      echo "$command" >> "$CHECK_LOG"
      printf 'output of %s\n#{TALLY}\n' "$command"
      [ "$command" != "$CHECK_SLOW" ] || { echo "    a_test.rb:1:in 'block'"; sleep 2; }
      case "|$CHECK_FAIL|" in *"|$command|"*) exit 1 ;; esac
    SH
    script(root, 'stubs/bundle', "command=\"${UNIT_TESTS:+$UNIT_TESTS }$*\"\n#{logged}")
    script(root, 'apps/fast-rspec/test/integration/command_line/run',
           "command=\"command_line/run${1:+ $1}\"\n#{logged}")
    { 'check-public-tree' => 'public-tree', 'check-scripts' => 'scripts', 'integration' => 'integration' }
      .each { |name, command| script(root, "bin/#{name}", "command=#{command}\n#{logged}") }
    script(root, 'bin/changed', CHANGED)
  end

  def script(root, name, body) = write_script(File.join(root, name), "#!/bin/sh\n#{body}")
end
