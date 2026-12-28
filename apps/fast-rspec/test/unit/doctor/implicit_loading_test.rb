# frozen_string_literal: true

require 'test_helper'
require 'rbconfig'
require 'fast_rspec/doctor'
require_relative 'support/examination'

# What upstream's gems had loaded without a line of the project's.
class DoctorImplicitLoadingTest < Minitest::Test
  include DoctorExamination

  # webmock had loaded them, through crack and hashdiff.
  USED = { 'lib/a.rb' => "# BigDecimal('1')\nREXML::Document.new(xml)\n",
           'spec/b_spec.rb' => "Hashdiff.diff(a, b)\n" }.freeze

  def test_libraries_are_named_with_what_to_require
    report = report_on(USED)

    assert_includes report, "add `gem 'rexml'` to the Gemfile and `require 'rexml/document'` to lib/a.rb: only webmock"
    assert_includes report, "add `gem 'hashdiff'` to the Gemfile and `require 'hashdiff'` to spec/b_spec.rb"
    refute_includes report, 'bigdecimal'
  end

  def test_a_library_that_is_required_or_still_there_needs_less
    files = { **USED, 'lib/a.rb' => "require 'rexml/document'\n" }
    report = report_on(files, 'differ' => %w[hashdiff], 'hashdiff' => [])

    assert_includes report, "add `gem 'rexml'` to the Gemfile: lib/a.rb requires it"
    refute_includes report, 'hashdiff'
  end

  def test_a_gem_that_is_still_a_part_of_ruby_needs_no_line
    line = "add `gem 'bigdecimal'` to the Gemfile and `require 'bigdecimal'` to lib/a.rb"
    left_ruby = !File.file?(File.join(RbConfig::CONFIG['rubylibdir'], 'bigdecimal.rb'))

    assert_equal left_ruby, report_on('lib/a.rb' => "BigDecimal('1')\n").include?(line)
  end

  # Upstream's gem reads the file when Bundler.require loads it, ours when something mentions SimpleCov.
  def test_coverage_that_only_bundler_had_started_is_named
    started = { '.simplecov' => "SimpleCov.start 'rails'\n", 'spec/spec_helper.rb' => "require 'fast_rspec'\n" }

    assert_includes report_on(started), "make `require 'simplecov'` the first line of spec/spec_helper.rb"
    [{ 'spec/spec_helper.rb' => "require 'simplecov'\n" }, { 'spec/support/cov.rb' => "SimpleCov.command_name 'a'\n" },
     { '.rspec' => "--require simplecov\n" }, { '.simplecov' => "SimpleCov.configure { }\n" }].each do |files|
      refute_includes report_on({ **started, **files }), "require 'simplecov'"
    end
  end

  # With simplecov-cobertura in the bundle, for example.
  def test_coverage_is_to_come_after_ours_where_upstreams_is_found_first
    Dir.mktmpdir do |gem|
      File.write("#{gem}/simplecov.rb", '')
      report = examine({ '.simplecov' => "SimpleCov.start\n", 'test/test_helper.rb' => "require 'fast_rspec'\n" },
                       named: %w[fast_rspec cobertura], load_path: [['simplecov', gem]],
                       needs: { 'cobertura' => %w[simplecov], 'simplecov' => [], 'fast_rspec' => [] }).last

      assert_includes report, "make `require 'fast_rspec'` and `require 'simplecov'` the first lines of test/test_h"
    end
  end

  def test_a_directory_in_bin_is_no_script
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p("#{root}/bin/tools")
      File.write("#{root}/.simplecov", "SimpleCov.start\n")

      assert_includes examine_in(root).last, "make `require 'simplecov'` the first line of the test helper"
    end
  end

  def test_what_a_generator_requires_is_there_in_the_app_that_runs_it
    bundle = { named: %w[fast_rspec], needs: { 'fast_rspec' => [] } }
    { 'lib/generators/a/b_generator.rb' => false, 'lib/a.rb' => true }.each do |file, told|
      report = examine({ file => "require 'active_support'\n" }, **bundle).last

      assert_equal told, report.include?("add `gem 'activesupport'` to the Gemfile: #{file} requires it")
    end
  end

  private

  def report_on(files, others = {})
    examine(files, named: ['fast_rspec', *others.keys], needs: { 'fast_rspec' => [], **others }).last
  end
end
