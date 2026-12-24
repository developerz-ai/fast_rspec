# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require 'fast_rspec/doctor'
require_relative 'support/examination'

# What a suite written for Minitest 5 has to change for 6.
class DoctorMinitestSixTest < Minitest::Test
  include DoctorExamination

  def test_expectations_that_minitest_6_dropped_are_counted
    files = { 'test/a_test.rb' => "it('a') { total.must_equal 3 }\n", 'test/b_test.rb' => "path.path_must_exist\n",
              'test/c_test.rb' => "_(x).must_equal 3\nvalue(x).wont_be :nil?\n  expect { x }.must_raise\n" \
                                  "}.must_raise KeyError\n# x.must_equal y\nheaders.must_revalidate\n" }
    report = examine(files).last

    assert_includes report, 'no `x.must_equal y`, which 2 files use (test/a_test.rb).'
    assert_includes report, "`gem 'minitest', '~> 5', require: false`"
    refute_includes examine(files, versions: { 'minitest' => Gem::Version.new('5.27.0') }).last, 'must_equal'
  end

  def test_plugins_that_nobody_loads_under_minitest_6_are_named
    { '' => true, 'Minitest.load_plugins' => false, 'Minitest.load :ci' => false, 'Minitest.load(*PLUGINS)' => false,
      "Minitest.load 'other', 'ci'" => false, 'Minitest.load :other # ci' => true,
      '# Minitest.load_plugins' => true }.each do |line, silent|
      report = with_plugin('minitest-ci', 'module Minitest; end', "require 'minitest/autorun'\n#{line}\n")

      assert_equal silent, report.include?('nothing here does it for minitest-ci: add `Minitest.load_plugins`'), line
    end
  end

  # The names may be on lines of their own.
  def test_a_plugin_that_is_loaded_by_name_says_nothing_about_another
    { 'Minitest.load :ci' => true, "Minitest.load \\\n  :ci" => true, "Minitest.load(\n  :ci\n)" => true,
      "Minitest.load \\\n  :ci, \\\n  :other" => false, "Minitest.load(\n  :ci,\n  'other'\n)" => false,
      "Minitest.load(\n  *PLUGINS\n)" => false }.each do |line, silent|
      report = with_two_plugins("require 'minitest/autorun'\n#{line}\n")

      assert_equal silent, report.include?('nothing here does it for minitest-other: add'), line
      refute_includes report, 'minitest-ci'
    end
  end

  # In a bundle of 200 gems each search asks the file system 200 times, and a large project has thousands
  # of `require`s for a few files.
  def test_a_feature_is_looked_for_once
    bundle = FastRspec::Doctor::Bundle.new(**NOTHING, load_path: [%w[a /a], %w[b /b]])
    searched = []
    found = File.stub(:file?, ->(path) { (searched << path) && path == '/b/x.rb' }) do
      %w[x y x y].map { |feature| bundle.provider(feature) }
    end

    assert_equal ['b', nil, 'b', nil], found
    assert_equal %w[/a/x.rb /b/x.rb /a/y.rb /b/y.rb], searched
  end

  def test_plugins_that_need_no_loading_are_left_out
    helper = "require 'minitest/ci'\n"

    [['minitest-ci', 'Minitest.register_plugin(:ci)'], ['railties', '']].each do |gem, code|
      refute_includes with_plugin(gem, code, helper), 'load_plugins'
    end
  end

  private

  def with_plugin(gem, code, helper)
    Dir.mktmpdir do |lib|
      FileUtils.mkdir_p("#{lib}/minitest")
      File.write("#{lib}/minitest/ci.rb", code)
      File.write("#{lib}/minitest/ci_plugin.rb", '')
      examine({ 'test/test_helper.rb' => helper }, load_path: [[gem, lib]]).last
    end
  end

  # minitest-ci and minitest-other.
  def with_two_plugins(helper)
    Dir.mktmpdir do |lib|
      load_path = %w[ci other].map do |name|
        FileUtils.mkdir_p("#{lib}/#{name}/minitest")
        File.write("#{lib}/#{name}/minitest/#{name}_plugin.rb", '')
        ["minitest-#{name}", "#{lib}/#{name}"]
      end
      examine({ 'test/test_helper.rb' => helper }, load_path: load_path).last
    end
  end
end
