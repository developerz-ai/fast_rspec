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
      { %w[-n 3] => '3', %w[-n3] => '3', %w[-n=3] => '3', %w[--workers=4] => '4',
        %w[--workers 5] => '5' }.each do |args, count|
        assert_equal([[[:minitest, []]], count], with_workers { suites(*args) })
      end
      assert_equal([[[:minitest, ['-n', '/cart/']]], nil], with_workers { suites('-n', '/cart/') })
    end
  end

  # RSpec's own -n would run nothing, and pass.
  def test_a_worker_flag_without_a_number_is_a_usage_error
    in_project('spec/a_spec.rb') do
      [%w[-n], %w[-n spec], %w[-n spec/a_spec.rb], %w[-n abc], %w[-n --seed 1], %w[-n=abc]].each do |args|
        assert_equal [64, "fast_rspec: -n takes a number of workers, as in `fast_rspec -n 4`. RSpec's own -n is " \
                          "--next-failure here\n"], refusal(*args), args.join(' ')
      end
      assert_match(/--workers takes a number of workers, as in `fast_rspec -n 4`$/, refusal('--workers', 'abc').last)
    end
  end

  # In full, or once there is a number.
  def test_rspec_keeps_its_next_failure
    in_project('spec/a_spec.rb') do
      assert_equal([[[:rspec, %w[-n]]], '2'], with_workers { suites('-n', '2', '-n') })
      assert_equal([[[:rspec, %w[--next-failure]]], nil], with_workers { suites('--next-failure') })
    end
  end

  # A pattern may look like a directory, and the name of a test like a file.
  def test_minitest_keeps_its_name_filter
    in_project('test/a_test.rb', 'test_a', 'spec/a_spec.rb') do
      %w[test_a ATest#test_a /tmp/ /cart/i creates].flat_map { |name| [['-n', name], ["-n=#{name}"]] }.each do |filter|
        assert_equal([[[:minitest, [*filter, 'test']]], nil], with_workers { suites(*filter, 'test') })
      end
      assert_match(/ RSpec's own .*, and Minitest's goes with its paths, as in `fast_rspec -n test_a test`$/,
                   refusal('-n', 'test_a').last)
      [%w[-n test/a_test.rb test], %w[-n test:3 test], %w[-n]].each { |args| assert_equal 64, refusal(*args).first }
    end
  end

  def test_a_word_that_is_neither_a_file_nor_a_command_is_a_usage_error
    in_project('test/a_test.rb', 'models') do
      { %w[dcotor] => 'Did you mean `fast_rspec doctor`?', %w[docter --fix] => 'Did you mean `fast_rspec doctor`?',
        %w[tiimings a.log] => 'Did you mean `fast_rspec timings`?', %w[reprot] => 'Did you mean `fast_rspec report`?',
        %w[help] => 'Did you mean `fast_rspec --help`?',
        %w[version] => 'Did you mean `fast_rspec --version`?', %w[nothing] => '`fast_rspec --help` lists them.' }
        .each do |args, hint|
          assert_equal [64, "fast_rspec: there is no file and no command #{args.first}. #{hint}\n"], refusal(*args)
        end
      assert_match(/: `fast_rspec doctor` takes no other argument than --fix$/, refusal('doctor', 'now').last)
      assert_equal [[:minitest, %w[models]]], suites('models')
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

  def test_failed_changed_and_watch_are_ours_and_exclude_each_other # rubocop:disable Minitest/MultipleAssertions
    in_project('test/a_test.rb') do
      assert_equal ['--failed', %w[-e --changed]], choice('--failed', '-e', '--changed', '--failed')
      assert_equal ['--changed', %w[--seed 1]], choice('--seed', '1', '--changed')
      assert_equal [nil, %w[-- --failed]], choice('--', '--failed')
      [%w[--failed --changed], %w[--watch --failed], %w[--failed --partition 1/2], %w[--failed=all]].each do |args|
        status = nil
        _out, err = capture_io { partition(*args) { |cli| status = cli.run } }

        assert_equal 64, status
        assert_match(/\Afast_rspec: (only one of .*--failed.*--watch|--failed .*partition|.*=all: .* no value)/, err)
      end
    end
  end

  def test_changed_and_watch_need_worker_processes
    in_project('test/a_test.rb') do
      FastRspec.configuration.stub(:pool, :thread) do
        %w[--changed --watch].each do |name|
          assert_equal [64, "fast_rspec: #{name} needs worker processes, and here they are threads\n"], refusal(name)
        end
      end
    end
  end

  def test_failed_without_a_failure_starts_nothing
    in_project('test/a_test.rb') do
      Dir.mkdir('tmp')
      statuses = []
      _out, err = capture_io do
        statuses << FastRspec::CLI.new(%w[--failed]).run
        log = FastRspec::Runner::RuntimeLog.local
        log.record(FastRspec::Runner::Group.new('test/a_test.rb', 'ATest'),
                   FastRspec::Runner::RuntimeLog::Entry.new(0.1, 1, false, {}))
        log.save
        statuses << FastRspec::CLI.new(%w[--failed]).run
      end

      assert_equal [1, 0], statuses
      assert_match(/nothing is known of an earlier run.*\n.*nothing to run/, err)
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

  # `-n` is for the forecast. `fast_rspec report -n x` would otherwise be RSpec's.
  def test_report_is_a_command_with_a_number_of_workers
    in_project('spec/a_spec.rb') do
      refusals = [%w[-n 3], %w[-n x], %w[--jsno]].map { |args| refusal('report', *args) }

      assert_equal [1, 64, 64], refusals.map(&:first)
      assert_match(/nothing is known of an earlier.* takes a number of workers.*usage: /m, refusals.map(&:last).join)
      FileUtils.touch('report')

      assert_equal [[:minitest, ['report']]], suites('report')
    end
  end

  private

  # The exit status and what is said, of a command line that starts nothing.
  def refusal(*args)
    status = nil
    _out, err = capture_io { with_workers { status = FastRspec::CLI.new(args, out: StringIO.new).run } }
    [status, err]
  end

  # The choice, and the arguments that are left.
  def choice(*args)
    cli = FastRspec::CLI.new(args, out: StringIO.new)
    cli.send(:extract_choice)
    %i[@choice @args].map { |name| cli.instance_variable_get(name) }
  end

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
