# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

# bin/check against stubbed tools: which stages run, and that no failure is lost.
class CheckTest < Bootstrap::Test
  BIN = File.expand_path('../../../../bin', __dir__).freeze
  LINT = ['exec rubocop --parallel|', 'public-tree'].freeze
  FAST = [*LINT, 'exec rake test|'].freeze
  CODE = [*FAST, 'exec rake compile|', 'exec rake test|1', 'exec rake smoke|'].freeze
  PORTABLE = [*FAST, 'exec rake smoke|'].freeze
  EXTRAS = ['exec rake test:oracles|', 'exec rake test:apps|'].freeze
  STAGE_NAMES = { 'exec rubocop --parallel|' => 'lint', 'public-tree' => 'public-tree',
                  'exec rake test|' => 'unit', 'exec rake test|1' => 'unit-pure-ruby',
                  'exec rake compile|' => 'compile', 'exec rake smoke|' => 'smoke',
                  'exec rake test:oracles|' => 'oracles', 'exec rake test:apps|' => 'apps' }.freeze

  COMPILE_GUARD = <<~SH
    if [ -n "$CHECK_SLOW_COMPILE" ]; then
      case "$command" in
        *compile*) sleep 0.5; touch "$TMPDIR/compiled" ;;
        *'rake test'* | *smoke*) [ -e "$TMPDIR/compiled" ] || exit 3 ;;
      esac
    fi
  SH

  def test_code_change_runs_every_required_stage
    assert_green CODE, run_check
  end

  def test_docs_only_change_runs_lint_alone
    assert_green LINT, run_check(code: false)
  end

  def test_fast_is_lint_and_unit_whatever_changed
    assert_green FAST, run_check('fast', code: false)
  end

  def test_full_adds_oracles_and_apps_even_without_a_change
    assert_green CODE + EXTRAS, run_check('full', code: false)
  end

  def test_other_engines_skip_the_native_stages
    %w[jruby truffleruby].each { |engine| assert_green PORTABLE, run_check(engine: engine) }
  end

  # The compile stub is slow and leaves a marker when done; see `fixture`.
  def test_compile_finishes_before_anything_that_loads_the_extension
    commands, _output, status = run_check(slow_compile: true)

    assert_equal [CODE.sort, 0], [commands.sort, status.exitstatus]
  end

  def test_each_failure_is_reported_and_the_other_stages_still_run
    (CODE + EXTRAS).each do |command|
      commands, output, status = run_check('full', failure: command)

      assert_equal [(CODE + EXTRAS).sort, 1], [commands.sort, status.exitstatus]
      assert_includes output, "✗ failed: #{STAGE_NAMES.fetch(command)}\n"
      assert_includes output, "    output of #{command}"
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

  def run_check(mode = nil, engine: 'ruby', failure: '', code: true, slow_compile: false)
    Dir.mktmpdir('check-test-') do |root|
      fixture(root)
      log = File.join(root, 'commands.log')
      env = { 'PATH' => "#{root}/stubs:/usr/bin:/bin", 'HOME' => root, 'TMPDIR' => root, 'CHECK_LOG' => log,
              'CHECK_ENGINE' => engine, 'CHECK_FAIL' => failure, 'CHECK_CODE' => code.to_s,
              'CHECK_SLOW_COMPILE' => slow_compile ? '1' : '' }
      output, status = Open3.capture2e(env, 'bash', "#{root}/bin/check", *mode, chdir: root, unsetenv_others: true)
      [File.exist?(log) ? File.readlines(log, chomp: true) : [], output, status]
    end
  end

  def fixture(root)
    FileUtils.mkdir_p(%w[bin/support stubs apps/fast-rspec].map { |dir| File.join(root, dir) })
    FileUtils.cp(File.join(BIN, 'check'), File.join(root, 'bin'))
    FileUtils.cp(File.join(BIN, 'support/env.sh'), File.join(root, 'bin/support'))
    logged = "echo \"$command\" >> \"$CHECK_LOG\"\necho \"output of $command\"\n[ \"$command\" != \"$CHECK_FAIL\" ]\n"
    script(root, 'stubs/bundle', "command=\"$*|${FAST_RSPEC_DISABLE_EXT-}\"\n#{COMPILE_GUARD}#{logged}")
    script(root, 'bin/check-public-tree', "command=public-tree\n#{logged}")
    script(root, 'stubs/ruby', "printf '%s' \"$CHECK_ENGINE\"\n")
    script(root, 'bin/changed', "if [ \"${1-}\" = --all ]; then echo code=true; else echo \"code=$CHECK_CODE\"; fi\n")
  end

  def script(root, name, body)
    path = File.join(root, name)
    File.write(path, "#!/bin/sh\n#{body}")
    File.chmod(0o700, path)
  end
end
