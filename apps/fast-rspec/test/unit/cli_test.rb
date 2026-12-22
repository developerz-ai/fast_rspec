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

  private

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
