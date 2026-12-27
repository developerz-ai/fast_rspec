# frozen_string_literal: true

require 'test_helper'
require_relative 'support/examination'

# Lines that end in a LoadError once the gems of the old stack are gone.
class DoctorOrphansTest < Minitest::Test
  include DoctorExamination

  LINE = "require 'parallel_tests/tasks'\n"

  # `bundle remove` is all the user has done, and from then on not even `rake -T` works.
  def test_a_line_that_loads_a_parallel_runner_is_named_with_and_without_the_gem
    [%w[fast_rspec parallel_tests], %w[fast_rspec]].each do |named|
      files = { 'Rakefile' => "require 'rake'\n#{LINE}", 'lib/tasks/ci.rake' => "  #{LINE}" }
      status, report = examine(files, named: named)

      assert_equal 1, status
      assert_equal %w[Rakefile:2 lib/tasks/ci.rake:1],
                   report.scan(%r{- (\S+) requires parallel_tests/tasks, which goes with parallel_tests: take}).flatten
    end
  end

  def test_a_line_that_may_fail_or_that_another_gem_serves_is_none
    rescued = "begin\n  #{LINE}rescue LoadError => e\n  warn e\nend\n"
    other = "begin\n  #{LINE}end\nbegin\n  a\nrescue LoadError\nend\n"
    found = [rescued, other, "# #{LINE}", "require 'parallel_tests_more'\n"].map do |rakefile|
      examine({ 'Rakefile' => rakefile }).last.include?('requires parallel_tests')
    end

    assert_equal [false, true, false, false], found
  end

  # As in discourse, whose runner began as a copy of the gem.
  def test_a_runner_of_the_projects_own_is_no_gem
    files = { 'lib/turbo_tests.rb' => "require_relative 'turbo_tests/runner'\n", 'lib/turbo_tests/runner.rb' => '',
              'lib/tasks/ci.rake' => "require 'turbo_tests/runner'\n", 'bin/turbo' => "require './lib/turbo_tests'\n" }

    refute_includes examine(files, named: %w[fast_rspec]).last, 'turbo_tests'
    assert_includes examine(files.slice('lib/tasks/ci.rake', 'bin/turbo'), named: %w[fast_rspec]).last, <<~TEXT
      To do:
        - lib/tasks/ci.rake:1 requires turbo_tests/runner, which goes with turbo_tests: take that out too, or whatever loads the file ends in a LoadError
        - bin/turbo:1 calls turbo_tests: rspec, minitest and rails test run on every core themselves
    TEXT
  end

  # A part of upstream's gem that ours does without.
  def test_a_file_that_only_the_replaced_gem_has_is_named
    Dir.mktmpdir do |gems|
      %w[upstream ours].each { |gem| FileUtils.mkdir_p("#{gems}/#{gem}/webmock") }
      %w[upstream/webmock/rspec upstream/webmock/more ours/webmock/rspec].each do |file|
        File.write("#{gems}/#{file}.rb", '')
      end
      report = examine({ 'config/a.rb' => "require 'webmock/more'\n", 'spec/b_spec.rb' => "require 'webmock/rspec'\n" },
                       named: %w[fast_rspec webmock], needs: { 'fast_rspec' => [], 'webmock' => [] },
                       load_path: [['webmock', "#{gems}/upstream"], ['fast_rspec', "#{gems}/ours"]]).last

      assert_equal %w[config/a.rb:1], report.scan(/- (\S+) requires \S+, which goes with webmock/).flatten
    end
  end
end
