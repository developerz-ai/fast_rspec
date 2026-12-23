# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'timeout'
require 'tmpdir'

# bin/check against stubbed tools: which stages run, and that no failure is lost.
class CheckTest < Minitest::Test
  BIN = File.expand_path('../../../../bin', __dir__).freeze
  LINT = ['exec rubocop --parallel', 'scripts', 'public-tree'].freeze
  FAST = [*LINT, 'exec rake test'].freeze
  CODE = [*FAST, 'exec rake smoke'].freeze
  COMMAND_LINE = 'command_line/run'
  MINITEST5 = 'command_line/run test/integration/command_line/minitest_test.rb'
  # Without STRICT, a failure of fast_rspec is only shown.
  APPS = 'STRICT=1 exec rake test:apps'
  EXTRAS = ['exec rake test:oracles', APPS, COMMAND_LINE, MINITEST5, 'integration'].freeze
  STAGE_NAMES = { 'exec rubocop --parallel' => 'lint', 'scripts' => 'scripts', 'public-tree' => 'public-tree',
                  'exec rake test' => 'unit', 'exec rake smoke' => 'smoke',
                  'exec rake test:oracles' => 'oracles', APPS => 'apps',
                  COMMAND_LINE => 'command-line', MINITEST5 => 'command-line-minitest-5',
                  'integration' => 'integration' }.freeze
  TALLY = '1 runs, 0 skips'

  def test_code_change_runs_every_required_stage
    assert_green CODE, run_check
  end

  def test_docs_only_change_runs_lint_alone
    assert_green LINT, run_check(code: false)
  end

  def test_fast_is_lint_and_unit_whatever_changed
    assert_green FAST, run_check('fast', code: false)
  end

  def test_full_adds_oracles_apps_and_command_lines_even_without_a_change
    assert_green CODE + EXTRAS, run_check('full', code: false)
  end

  def test_each_failure_is_reported_and_the_other_stages_still_run
    (CODE + EXTRAS).each do |command|
      commands, output, status = run_check('full', failure: command)

      assert_equal [(CODE + EXTRAS).sort, 1], [commands.sort, status.exitstatus]
      assert_includes output, "✗ failed: #{STAGE_NAMES.fetch(command)}\n"
      again = "again, in apps.fast-rspec: .*#{command.sub(/.*exec /, '')}"

      assert_match(/^    output of #{command}\n    #{TALLY}\n  #{again}$/, output)
    end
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

        assert_equal [130, heeds.include?('cleaned')], [status.exitstatus, !Dir["#{root}/**/cleaned"].empty?], output
        stage = Integer(File.read("#{root}/test"))
        # One that was killed is there until the system has cleared it away.
        assert_raises(Errno::ESRCH, heeds) { 100.times { Process.kill(0, stage) && sleep(0.05) } }
      end
    end
  end

  def test_unknown_mode_is_a_usage_error
    commands, _output, status = run_check('ful')

    assert_equal [], commands
    assert_equal 64, status.exitstatus
  end

  private

  # Its output and status, when it is told to while its unit tests run.
  def stopped(root)
    env = environment(root).merge('STAGES_GRACE' => '1')
    Open3.popen2e(env, 'bash', "#{root}/bin/check", 'fast', chdir: root, unsetenv_others: true) do |_in, out, check|
      sleep 0.02 until File.size?("#{root}/test")
      Process.kill('TERM', check.pid)
      return [Timeout.timeout(20) { out.read }, check.value]
    end
  end

  def assert_green(expected, result)
    commands, output, status = result

    assert_equal expected.sort, commands.sort
    assert_equal 0, status.exitstatus
    assert_includes output, '✓ all green'
  end

  def run_check(mode = nil, failure: '', slow: '', code: true)
    Dir.mktmpdir('check-test-') do |root|
      fixture(root)
      env = environment(root, failure: failure, slow: slow, code: code)
      log = env.fetch('CHECK_LOG')
      output, status = Open3.capture2e(env, 'bash', "#{root}/bin/check", *mode, chdir: root, unsetenv_others: true)
      [File.exist?(log) ? File.readlines(log, chomp: true) : [], output, status]
    end
  end

  def environment(root, failure: '', slow: '', code: true)
    { 'PATH' => "#{root}/stubs:/usr/bin:/bin", 'HOME' => root, 'TMPDIR' => root,
      'CHECK_LOG' => File.join(root, 'commands.log'), 'CHECK_FAIL' => failure, 'CHECK_CODE' => code.to_s,
      'CHECK_SLOW' => slow, 'STAGES_REPORT_SECONDS' => '0.5', 'FAST_RSPEC_DEV_LIMITS' => 'off' }
  end

  def fixture(root)
    directories = %w[bin/support stubs apps/fast-rspec/test/integration/command_line]
    FileUtils.mkdir_p(directories.map { |dir| File.join(root, dir) })
    FileUtils.cp(File.join(BIN, 'check'), File.join(root, 'bin'))
    FileUtils.cp(Dir[File.join(BIN, 'support/*.sh')], File.join(root, 'bin/support'))
    logged = <<~SH
      echo "$command" >> "$CHECK_LOG"
      printf 'output of %s\n#{TALLY}\n' "$command"
      [ "$command" != "$CHECK_SLOW" ] || { echo "    a_test.rb:1:in 'block'"; sleep 2; }
      [ "$command" != "$CHECK_FAIL" ]
    SH
    script(root, 'stubs/bundle', "command=\"${STRICT:+STRICT=$STRICT }$*\"\n#{logged}")
    script(root, 'apps/fast-rspec/test/integration/command_line/run',
           "command=\"command_line/run${1:+ $1}\"\n#{logged}")
    { 'check-public-tree' => 'public-tree', 'check-scripts' => 'scripts', 'integration' => 'integration' }
      .each { |name, command| script(root, "bin/#{name}", "command=#{command}\n#{logged}") }
    script(root, 'bin/changed', "if [ \"${1-}\" = --all ]; then echo code=true; else echo \"code=$CHECK_CODE\"; fi\n")
  end

  def script(root, name, body)
    path = File.join(root, name)
    File.write(path, "#!/bin/sh\n#{body}")
    File.chmod(0o700, path)
  end
end
