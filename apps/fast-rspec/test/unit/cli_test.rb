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

  def test_partition_after_option_terminator_is_not_consumed
    in_project('test/a_test.rb') do
      assert_equal [nil, ['--', '--partition=2/5']], partition('--', '--partition=2/5')
    end
  end

  def test_partition_must_not_consume_a_framework_option_value
    in_project('test/a_test.rb') do
      assert_equal [nil, ['--name', '--partition=2/5']], partition('--name', '--partition=2/5')
    end
  end

  def test_what_is_no_partition_is_a_usage_error
    in_project('test/a_test.rb') do
      [%w[--partition 6/5], %w[--partition=0/5], %w[--partition]].each do |args|
        status = nil
        _out, err = capture_io { partition(*args) { |cli| status = cli.run } }

        assert_equal 64, status
        assert_includes err, '--partition takes a part such as 2/5'
      end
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
