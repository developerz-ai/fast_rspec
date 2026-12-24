# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `fast_rspec --failed` as a program. Which tests pass depends on a file that they read.
class FailedRunTest < Minitest::Test
  EXE = File.expand_path('../../../exe/fast_rspec', __dir__)

  SPEC = <<~RUBY
    %w[a b].each { |name| RSpec.describe(name) { it('x') { expect(File.read('good')).to include name } } }
  RUBY
  # Without workers the tests of the second class run on Minitest's own threads, once all others are done.
  TEST = <<~RUBY
    class ATest < Minitest::Test
      def test_x = assert_includes(File.read('good'), 'a')
    end
    class BTest < Minitest::Test
      parallelize_me!
      def test_x = assert_includes(File.read('good'), 'b')
    end
    class CTest < Minitest::Test
      def test_x = assert(true)
    end
  RUBY

  # The first run has workers, as nobody knows how long it takes. The second one does without.
  RUNS = [['a'], %w[ab a]].freeze

  def test_only_what_failed_runs_again_until_it_passes # rubocop:disable Minitest/MultipleAssertions
    RUNS.product([['spec/a_spec.rb', SPEC, 2], ['test/a_test.rb', TEST, 3]]).each do |runs, (file, content, size)|
      in_project(file => content) do
        runs.each { |good| assert_equal [size, good == 'ab'], run_with(good) }

        assert_equal [1, false], run_with('a', '--failed')
        assert_equal [1, true], run_with('ab', '--failed')
        assert_equal [0, true], run_with('ab', '--failed')
      end
    end
  end

  def test_of_two_suites_the_one_that_failed
    in_project('spec/a_spec.rb' => SPEC, 'test/a_test.rb' => TEST.lines.last(3).join) do
      run_with('a')
      out, = run_command('--failed')

      assert_match(/\Afast_rspec: --failed: 1 test class or group in spec.a_spec.rb\n/, out)
      refute_match(/ runs, /, out)
    end
  end

  private

  # The number of tests that ran, and whether all is well.
  def run_with(good, *)
    File.write('good', good)
    out, status = run_command(*)
    [out[/^(\d+) (?:examples?|runs),/, 1].to_i, status.success?]
  end

  def run_command(*)
    # A worker's TEST_ENV_NUMBER stands for a single one, and such a run keeps no log.
    env = %w[FAST_RSPEC_WORKERS FAST_RSPEC_PARTITION SPEC_OPTS TEST_ENV_NUMBER].to_h { |name| [name, nil] }
    Open3.capture2e(env, RbConfig.ruby, EXE, *)
  end

  def in_project(files, &)
    Dir.mktmpdir do |dir|
      files.merge('tmp/.keep' => '').each do |file, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), content)
      end
      Dir.chdir(dir, &)
    end
  end
end
