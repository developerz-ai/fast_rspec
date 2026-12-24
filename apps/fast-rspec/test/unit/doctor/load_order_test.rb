# frozen_string_literal: true

require 'test_helper'
require_relative 'support/examination'

# Which file loads upstream's Minitest where that is found before ours, whatever the files are called.
class DoctorLoadOrderTest < Minitest::Test
  include DoctorExamination

  FEATURES = %w[minitest minitest/autorun minitest/mock].freeze
  AUTORUN = "require 'minitest/autorun'\n"
  PLAIN = "class A < Minitest::Test\nend\n"

  def test_the_helper_is_named_that_the_tests_load
    { "require 'helper'\n" => 'test/helper.rb', "require_relative '../setup'\n" => 'test/setup.rb',
      "require File.expand_path('../../helper', __FILE__)\n" => 'test/helper.rb',
      "require File.join(__dir__, '..', 'nothing')\nrequire './test/base'\n" => 'test/base.rb' }.each do |line, helper|
      assert_equal [helper], misled({ 'test/unit/test_a.rb' => line + PLAIN, helper => AUTORUN }), line
      assert_empty misled({ 'test/unit/test_a.rb' => line + PLAIN, helper => "require 'fast_rspec'\n#{AUTORUN}" }), line
    end
  end

  # The one that does it, not the one that loads that.
  def test_a_file_behind_the_helper_is_followed
    files = { 'test/test_a.rb' => "require 'helper'\n", 'test/helper.rb' => "require 'support/env'\n#{AUTORUN}",
              'test/support/env.rb' => "require_relative '../helper'\nA = 1\n" }

    assert_equal %w[test/helper.rb], misled(files)
    assert_equal %w[test/support/env.rb], misled({ **files, 'test/support/env.rb' => AUTORUN })
    assert_empty misled({ **files, 'test/support/env.rb' => "require 'fast_rspec'\n" })
  end

  # Such a project has its specs where RSpec's would be.
  def test_specs_of_minitest_are_told_from_those_of_rspec_by_what_they_load
    files = { 'spec/a_spec.rb' => "#{AUTORUN}describe('a') { }\n" }
    status, report = with_minitest_ahead(files)

    assert_equal 1, status
    assert_match(%r{^  minitest  spec/, 1 file\n  what is in spec/ is for Minitest: start it with `bundle}, report)
    assert_includes report, "make `require 'fast_rspec'` the first line of spec/a_spec.rb, or upstream's minitest"
  end

  def test_a_word_of_rspec_makes_them_rspecs
    [{ '.rspec' => '' }, { 'spec/spec_helper.rb' => "RSpec.configure { |c| c.expect_with :minitest }\n" },
     { 'spec/b_spec.rb' => "require 'rspec'\n" }].each do |more|
      status, report = with_minitest_ahead({ 'spec/a_spec.rb' => "require 'minitest/mock'\n", **more })

      assert_equal 0, status, more
      assert_match(%r{^  rspec     spec/}, report)
    end
    assert_match(%r{^  rspec     spec/}, examine({ 'spec/a_spec.rb' => "# not RSpec\n" }).last)
  end

  def test_both_directories_may_be_minitests
    files = { 'spec/a_spec.rb' => "require 'minitest/spec'\n# no RSpec\n", 'test/b_test.rb' => '' }

    assert_includes examine(files).last, "  minitest  spec/ and test/, 2 files\n"
  end

  private

  def misled(files)
    with_minitest_ahead(files).last[/the first line of (.*), or upstream's minitest/, 1].to_s.split(', ')
  end

  # As for the sake of minitest-reporters.
  def with_minitest_ahead(files)
    Dir.mktmpdir do |gems|
      %w[minitest ours].each do |gem|
        FileUtils.mkdir_p("#{gems}/#{gem}/minitest")
        FEATURES.each { |feature| File.write("#{gems}/#{gem}/#{feature}.rb", '') }
      end
      File.write("#{gems}/ours/fast_rspec.rb", '')
      examine(files, named: %w[fast_rspec reporters],
                     load_path: [['minitest', "#{gems}/minitest"], ['fast_rspec', "#{gems}/ours"]],
                     needs: { 'reporters' => %w[minitest], 'minitest' => [], 'fast_rspec' => [] })
    end
  end
end
