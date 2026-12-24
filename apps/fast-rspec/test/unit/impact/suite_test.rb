# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/cli'
require 'fast_rspec/impact'
require 'fileutils'
require 'tmpdir'

class ImpactSuiteTest < Minitest::Test
  SPECS = %w[spec/a_spec.rb spec/models/b_spec.rb].freeze
  TESTS = %w[test/a_test.rb test/models/b_test.rb test/test_c.rb].freeze

  def test_all_files_or_those_asked_for # rubocop:disable Minitest/MultipleAssertions
    in_project(*SPECS, *TESTS, 'spec/support/x.rb') do
      assert_equal SPECS, suite(:rspec).files.sort
      assert_equal %w[spec/models/b_spec.rb], suite(:rspec, 'spec/models').files
      assert_equal %w[spec/a_spec.rb], suite(:rspec, 'spec/a_spec.rb:12').files
      assert_equal TESTS, suite(:minitest).files
      assert_equal %w[test/models/b_test.rb], suite(:minitest, 'test/models').files
    end
  end

  def test_rails_leaves_out_system_tests
    in_project(*TESTS, 'test/system/d_test.rb', 'bin/rails') do
      assert_equal %w[test/a_test.rb test/models/b_test.rb], suite(:minitest).files.sort
      assert_equal %w[test/system/d_test.rb], suite(:minitest, 'test/system').files
    end
  end

  def test_the_pattern_of_the_project_counts
    in_project(*SPECS, 'checks/c.check.rb', '.rspec': "--pattern checks/*.check.rb\n") do
      assert_equal %w[checks/c.check.rb], suite(:rspec).files
      # It would add its files to those that are named.
      assert_equal %w[-fd --pattern], suite(:rspec, '-fd').narrowed(['checks/c.check.rb']).first(2)
    end
  end

  def test_arguments_for_some_of_the_files
    in_project(*SPECS) do
      suite = suite(:rspec, '--seed', '1', 'spec/a_spec.rb:12', 'spec/a_spec.rb:20', 'spec/models')

      assert_equal %w[--seed 1 spec/a_spec.rb:12 spec/a_spec.rb:20], suite.narrowed(%w[spec/a_spec.rb])
      assert_equal %w[--seed 1 spec/models/b_spec.rb], suite.narrowed(%w[spec/models/b_spec.rb])
    end
  end

  def test_options_that_make_no_difference_to_the_tests
    in_project(*SPECS) do
      assert_equal '', suite(:rspec, '--seed', '1', '-f', 'd', '--format=json', '--no-color', 'spec/models').options
      assert_equal '--tag slow -e x', suite(:rspec, '--tag', 'slow', '--seed', '1', '-e', 'x').options
      assert_equal 'spec/a_spec.rb:12', suite(:rspec, 'spec/a_spec.rb:12').options
    end
  end

  private

  def suite(framework, *args)
    paths = args.each_index.select { |index| args[index].match?(/\A(spec|test)/) }
    FastRspec::Impact::Suite.new(framework, args, paths)
  end

  def in_project(*files, **contents, &)
    files += contents.keys.map(&:to_s)
    Dir.mktmpdir do |dir|
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), contents.fetch(file.to_sym, ''))
      end
      Dir.chdir(File.realpath(dir), &)
    end
  end
end
