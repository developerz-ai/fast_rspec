# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/cli'
require 'fileutils'
require 'stringio'
require 'tmpdir'

class CLITest < Minitest::Test
  def test_without_paths_runs_the_suites_that_exist
    in_project('spec/a_spec.rb', 'test/a_test.rb') { assert_equal [[:rspec, []], [:minitest, []]], suites }
    in_project('test/a_test.rb') { assert_equal [[:minitest, ['--seed', '7']]], suites('--seed', '7') }
    in_project('lib/a.rb') { assert_equal [], suites }
  end

  def test_paths_pick_the_framework
    in_project('spec/a_spec.rb', 'test/a_test.rb') do
      assert_equal [[:rspec, ['spec/a_spec.rb:12']]], suites('spec/a_spec.rb:12')
      assert_equal [[:rspec, ['-fd', 'spec/a_spec.rb[1:2]']], [:minitest, ['-fd', 'test/a_test.rb']]],
                   suites('-fd', 'spec/a_spec.rb[1:2]', 'test/a_test.rb')
    end
  end

  def test_option_values_are_no_paths_and_keep_their_place
    in_project('spec/a_spec.rb', 'spec/support/setup.rb', 'test/a_test.rb') do
      assert_equal [[:rspec, ['spec/a_spec.rb', '--require', './spec/support/setup.rb']]],
                   suites('spec/a_spec.rb', '--require', './spec/support/setup.rb')
      assert_equal [[:rspec, ['--example', 'test', 'spec/a_spec.rb']]], suites('--example', 'test', 'spec/a_spec.rb')
      assert_equal [[:rspec, ['-I', 'test']], [:minitest, ['-I', 'test']]], suites('-I', 'test')
    end
  end

  def test_worker_flag_forms_are_consumed_and_minitest_name_filter_is_not
    in_project('test/a_test.rb') do
      { ['-n', '3'] => '3', ['-n3'] => '3', ['--workers=4'] => '4', ['--workers', '5'] => '5' }.each do |args, count|
        assert_equal([[[:minitest, []]], count], with_workers { suites(*args) })
      end
      assert_equal([[[:minitest, ['-n', '/cart/']]], nil], with_workers { suites('-n', '/cart/') })
    end
  end

  def test_partition_flag_forms
    in_project('test/a_test.rb') do
      [['--partition', '2/5'], ['--partition=2/5']].each do |args|
        assert_equal ['2/5', ['-v']], partition(*args, '-v')
      end
      assert_equal [nil, ['-v']], partition('-v')
    end
  end

  # `-e` takes the `-t` here, so what follows is an option again.
  def test_the_value_of_another_option_and_what_follows_two_dashes_is_not_ours
    in_project('test/a_test.rb') do
      [%w[-e --partition=2/5], %w[-e --partition 2/5], %w[-- --partition=2/5]].each do |args|
        assert_equal [nil, args], partition(*args)
      end
      assert_equal ['2/5', %w[-e -t]], partition('-e', '-t', '--partition', '2/5')
      [%w[-e -n3], %w[-t --workers 4], %w[-- -n 3]].each do |args|
        assert_equal([[[:minitest, args]], nil], with_workers { suites(*args) })
      end
    end
  end

  def test_partition_auto_is_the_job_of_the_ci_system
    in_project('test/a_test.rb') do
      with_env('GITLAB_CI' => 'true', 'CI_NODE_INDEX' => '2', 'CI_NODE_TOTAL' => '3') do
        assert_equal ['2/3', []], partition('--partition', 'auto')
      end
    end
  end

  def test_what_is_no_partition_is_a_usage_error
    in_project('test/a_test.rb') do
      [%w[--partition 6/5], %w[--partition=0/5], %w[--partition], %w[--partition auto]].each do |args|
        status = nil
        _out, err = capture_io { with_env('GITHUB_ACTIONS' => 'true') { partition(*args) { |cli| status = cli.run } } }

        assert_equal 64, status
        assert_match(%r{fast_rspec: --partition: (".*" is no part such as 2/5|GitHub Actions does not number)}, err)
      end
    end
  end

  def test_timings_is_a_command_unless_there_is_a_file_of_that_name
    in_project('spec/a_spec.rb') do
      status = nil
      _out, err = capture_io { status = FastRspec::CLI.new(%w[timings missing.log]).run }

      assert_equal [1, "fast_rspec: no file missing.log\n"], [status, err]
      FileUtils.touch('timings')

      assert_equal [[:minitest, ['timings']]], suites('timings')
    end
  end

  private

  # What the environment and the arguments are afterwards.
  def partition(*args)
    before = ENV.delete('FAST_RSPEC_PARTITION')
    cli = FastRspec::CLI.new(args, out: StringIO.new)
    block_given? ? yield(cli) : cli.send(:extract_partition)
    [ENV.fetch('FAST_RSPEC_PARTITION', nil), cli.instance_variable_get(:@args)]
  ensure
    ENV['FAST_RSPEC_PARTITION'] = before
  end

  def suites(*args)
    cli = FastRspec::CLI.new(args, out: StringIO.new)
    cli.send(:extract_workers)
    cli.suites_to_run
  end

  # On no CI system but the one given.
  def with_env(variables)
    names = [*FastRspec::Runner::ParallelJob::SYSTEMS.keys, 'GITHUB_ACTIONS', *variables.keys].uniq
    before = names.to_h { |name| [name, ENV.fetch(name, nil)] }
    ENV.update(before.transform_values { nil }.merge(variables))
    yield
  ensure
    ENV.update(before)
  end

  def with_workers
    before = ENV.delete('FAST_RSPEC_WORKERS')
    [yield, ENV.fetch('FAST_RSPEC_WORKERS', nil)]
  ensure
    ENV['FAST_RSPEC_WORKERS'] = before
  end

  def in_project(*files, &)
    Dir.mktmpdir do |dir|
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        FileUtils.touch(File.join(dir, file))
      end
      Dir.chdir(dir, &)
    end
  end
end
