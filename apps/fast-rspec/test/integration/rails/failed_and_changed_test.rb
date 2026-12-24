# frozen_string_literal: true

require_relative 'helper'

# `fast_rspec --failed` and `--changed` with the ways a Rails suite can have it about workers, and with too few tests
# for Rails to start any by itself.
# rubocop:disable-next Minitest/MultipleAssertions -- booting an app is slow, so each test looks at a run from all sides
class FailedAndChangedTest < Minitest::Test
  include RailsAppHelper

  # What a model's code is, and a test that needs it.
  MODEL = "class %s\n  def value = 1\nend\n"
  TEST = <<~RUBY
    require 'test_helper'
    class %1$sTest < ActiveSupport::TestCase
      2.times { |index| test("value \#{index}") { assert_equal 1, %1$s.new.value } }
    end
  RUBY

  WAYS = { 'nothing' => '', 'a threshold' => 'parallelize(workers: 3)',
           'one worker' => 'parallelize(workers: 1)' }.freeze

  def test_failed_runs_what_failed_until_it_passes
    each_way do
      break_and_mend('alpha') { assert_ran 4, fast_rspec, failures: 2 }

      assert_ran 2, fast_rspec('--failed')
      assert_output(fast_rspec('--failed'), /--failed: nothing to run/)
    end
  end

  # The file that only a failing test needs is still known when it is mended.
  def test_changed_runs_what_needs_the_file
    each_way('nothing', 'a threshold') do
      assert_ran 4, fast_rspec('--changed')
      assert_output(fast_rspec('--changed'), /--changed: none of 2 test files/)
      break_and_mend('alpha') { assert_ran 2, fast_rspec('--changed'), failures: 2 }

      assert_ran 2, fast_rspec('--changed')
    end
  end

  def test_changed_runs_everything_if_the_suite_wants_one_process
    each_way('one worker') do
      2.times do
        outcome = fast_rspec('--changed')

        assert_ran 4, outcome
        assert_output(outcome, /--changed has learned nothing/)
      end
    end
  end

  private

  # The app has this gem by `path:`, so to edit it while the test runs is a change that all tests can depend on.
  def each_way(*names)
    before = gem_files
    WAYS.slice(*(names.empty? ? WAYS.keys : names)).each_value do |call|
      in_app(files) do
        write('test/test_helper.rb', "#{read('test/test_helper.rb')}\nclass ActiveSupport::TestCase\n  #{call}\nend\n")
        yield
      end
    end
  rescue Minitest::Assertion
    raise if gem_files == before

    skip 'somebody has edited fast_rspec while this ran'
  end

  def gem_files = Dir["#{ROOT}/**/*.rb"].to_h { |file| [file, File.mtime(file)] }

  def files
    %w[Alpha Beta].each_with_object({ 'tmp/.keep' => '' }) do |name, files|
      files["app/models/#{name.downcase}.rb"] = format(MODEL, name)
      files["test/models/#{name.downcase}_test.rb"] = format(TEST, name)
    end
  end

  def break_and_mend(model)
    path = "app/models/#{model}.rb"
    code = read(path)
    write(path, code.sub('= 1', '= 2'))
    yield
    write(path, code)
  end

  def fast_rspec(*) = run_command('ruby', "#{ROOT}/exe/fast_rspec", *)

  def assert_ran(count, outcome, failures: 0)
    assert_output(outcome, /^#{count} runs, #{count} assertions, #{failures} failures, 0 errors/)
    assert_equal failures.zero?, outcome.success?
  end
end
