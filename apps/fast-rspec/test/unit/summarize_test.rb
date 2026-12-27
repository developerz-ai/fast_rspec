# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'
require_relative 'support/script_files'

# bin/summarize: what the summary of a CI job says about a command that failed.
class SummarizeTest < Minitest::Test
  include ScriptFiles

  parallelize_me!

  SCRIPT = File.expand_path('../../../../bin/summarize', __dir__).freeze
  MINITEST = <<~TEXT
    1 runs, 0 skips
      1) Failure:
    VersionTest#test_a b [c] [test/unit/version_test.rb:7]:
    Expected: 1

      2) Error:
    FactoryBotTests::WiringTest#test_d:
    NameError: x

    Reproduce: FAST_RSPEC_WORKERS=2 SEED=1 FAST_RSPEC_SEQUENCE='VersionTest[1-2]' bundle exec /ruby exe/minitest a_test.rb
  TEXT

  ORACLE = <<~TEXT
    The end of x's log:
          1) Failure:
        BTest#test_b [b_test.rb:3]:

    Failed in x: 2 failure(s)
      ATest#test_a
      rspec ./a_spec.rb:3 # a b

    suites: 1
      1 passed
  TEXT

  def test_a_command_that_succeeds_leaves_no_summary
    assert_equal ["said\n", 0, ''], summarize('bin/test {}', 'said')
  end

  # Those of a run that a test has started are indented, or no longer at the start of a line.
  def test_a_command_that_succeeds_names_what_failed_at_first
    clash = "Failed with other tests around, passed alone:\n  ATest: test_a in a_test.rb, Expected: 1\nThey share"

    assert_equal <<~TEXT, summarize('bin/test {}', "#{clash}\n#{clash.gsub(/^/, '    ')}").last
      ### Passed only when they ran again, alone

      ```text
        ATest: test_a in a_test.rb, Expected: 1
      ```
    TEXT
  end

  def test_output_and_exit_status_stay_what_they_are_wherever_it_runs
    assert_equal [MINITEST, 3], summarize('bin/test {}', MINITEST.chomp, status: 3).first(2)
    assert_equal [MINITEST, 3, ''], summarize('bin/test {}', MINITEST.chomp, status: 3, 'GITHUB_STEP_SUMMARY' => nil)
  end

  def test_the_failed_tests_and_the_commands_that_repeat_them
    assert_equal <<~TEXT, summary('bin/test {}', MINITEST)
      ### What failed

      ```text
      VersionTest#test_a b [c]
      FactoryBotTests::WiringTest#test_d
      ```

      To repeat it in a checkout:

      ```sh
      bin/test test/unit/version_test.rb -n test_a\\ b\\ \\[c\\]
      bin/test test/unit/factory_bot/wiring_test.rb -n test_d
      ```

      And if it passes, with what ran before it:

      ```sh
      FAST_RSPEC_WORKERS=2 SEED=1 FAST_RSPEC_SEQUENCE='VersionTest[1-2]' bin/test
      ```
    TEXT
  end

  # bin/integration shows the output of a stage that failed indented.
  def test_the_tests_of_a_stage_and_another_ruby
    text = summary('bin/integration databases -- {}', MINITEST.gsub(/^/, '    '), 'RUBY' => 'jruby-10.1')

    assert_includes text, "\nVersionTest#test_a b [c]\n"
    assert_includes text, "\nRBENV_VERSION=jruby-10.1 bin/integration databases -- test/unit/version_test.rb -n test_a"
    assert_match(/^RBENV_VERSION=jruby-10.1 FAST_RSPEC_WORKERS=2 .* bin.integration databases$/, text)
  end

  # Those of an upstream suite or of a demo app are not ours to run alone. The list of the suite has them all.
  def test_the_examples_and_tests_of_another_project
    assert_equal <<~TEXT, summary('bin/rake test:oracles ORACLE=x', ORACLE)
      ### What failed

      ```text
      Failed in x: 2 failure(s)
        ATest#test_a
        rspec ./a_spec.rb:3 # a b
      ```

      To repeat it in a checkout:

      ```sh
      bin/rake test:oracles ORACLE=x
      ```
    TEXT
  end

  def test_what_failed_before_any_test_ran_shows_its_last_words
    text = summary('bin/test {}', "#{"line\n" * 50}\nSyntaxError: x")

    assert_includes text, 'no test is named'
    assert_equal [29, 1], [text.scan(/^line$/).size, text.scan(/^SyntaxError: x$/).size]
    assert_includes text, "```sh\nbin/test\n```"
  end

  def test_without_a_command_it_is_a_usage_error
    assert_equal 64, Open3.capture2e('bash', SCRIPT, 'bin/test {}').last.exitstatus
  end

  private

  def summary(repeat, output, env = {}) = summarize(repeat, output, status: 1, **env).last

  # What it prints, its status and the summary, for a command with this output and status.
  def summarize(repeat, output, status: 0, **env)
    Dir.mktmpdir('summarize-test-') do |dir|
      write_script("#{dir}/ruby", "#!/bin/sh\nprintf '%s' \"${RUBY:-$(cat .ruby-version).9}\"\n")
      File.write("#{dir}/summary", '')
      env = { 'PATH' => "#{dir}:#{ENV.fetch('PATH')}", 'TMPDIR' => dir, 'GITHUB_STEP_SUMMARY' => "#{dir}/summary",
              **env }
      printed, result = Open3.capture2e(env, 'bash', SCRIPT, repeat, '--', 'sh', '-c', 'printf "%s\n" "$1"; exit "$2"',
                                        'sh', output, status.to_s)
      [printed, result.exitstatus, File.read("#{dir}/summary")]
    end
  end
end
