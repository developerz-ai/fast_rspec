# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

# bin/check against stubbed tools: which stages run, and that no failure is lost.
class CheckTest < Minitest::Test
  BIN = File.expand_path('../../../../bin', __dir__).freeze
  LINT = ['exec rubocop --parallel', 'public-tree'].freeze
  FAST = [*LINT, 'exec rake test'].freeze
  CODE = [*FAST, 'exec rake smoke'].freeze
  COMMAND_LINE = 'command_line/run'
  MINITEST5 = 'command_line/run test/integration/command_line/minitest_test.rb'
  # Without STRICT, a failure of fast_rspec is only shown.
  APPS = 'STRICT=1 exec rake test:apps'
  EXTRAS = ['exec rake test:oracles', APPS, COMMAND_LINE, MINITEST5].freeze
  STAGE_NAMES = { 'exec rubocop --parallel' => 'lint', 'public-tree' => 'public-tree',
                  'exec rake test' => 'unit', 'exec rake smoke' => 'smoke',
                  'exec rake test:oracles' => 'oracles', APPS => 'apps',
                  COMMAND_LINE => 'command-line', MINITEST5 => 'command-line-minitest-5' }.freeze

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
      assert_match(/^    output of #{command}\n  again, in apps.fast-rspec: .*#{command.sub(/.*exec /, '')}$/, output)
    end
  end

  def test_unknown_mode_is_a_usage_error
    commands, _output, status = run_check('ful')

    assert_equal [], commands
    assert_equal 64, status.exitstatus
  end

  private

  def assert_green(expected, result)
    commands, output, status = result

    assert_equal expected.sort, commands.sort
    assert_equal 0, status.exitstatus
    assert_includes output, '✓ all green'
  end

  def run_check(mode = nil, failure: '', code: true)
    Dir.mktmpdir('check-test-') do |root|
      fixture(root)
      log = File.join(root, 'commands.log')
      env = { 'PATH' => "#{root}/stubs:/usr/bin:/bin", 'HOME' => root, 'TMPDIR' => root, 'CHECK_LOG' => log,
              'CHECK_FAIL' => failure, 'CHECK_CODE' => code.to_s }
      output, status = Open3.capture2e(env, 'bash', "#{root}/bin/check", *mode, chdir: root, unsetenv_others: true)
      [File.exist?(log) ? File.readlines(log, chomp: true) : [], output, status]
    end
  end

  def fixture(root)
    directories = %w[bin/support stubs apps/fast-rspec/test/integration/command_line]
    FileUtils.mkdir_p(directories.map { |dir| File.join(root, dir) })
    FileUtils.cp(File.join(BIN, 'check'), File.join(root, 'bin'))
    FileUtils.cp(File.join(BIN, 'support/env.sh'), File.join(root, 'bin/support'))
    logged = "echo \"$command\" >> \"$CHECK_LOG\"\necho \"output of $command\"\n[ \"$command\" != \"$CHECK_FAIL\" ]\n"
    script(root, 'stubs/bundle', "command=\"${STRICT:+STRICT=$STRICT }$*\"\n#{logged}")
    script(root, 'apps/fast-rspec/test/integration/command_line/run',
           "command=\"command_line/run${1:+ $1}\"\n#{logged}")
    script(root, 'bin/check-public-tree', "command=public-tree\n#{logged}")
    script(root, 'bin/changed', "if [ \"${1-}\" = --all ]; then echo code=true; else echo \"code=$CHECK_CODE\"; fi\n")
  end

  def script(root, name, body)
    path = File.join(root, name)
    File.write(path, "#!/bin/sh\n#{body}")
    File.chmod(0o700, path)
  end
end
