# frozen_string_literal: true

require 'test_helper'
require_relative 'support/examination'

# They look for upstream's gems in the bundle, by name.
class DoctorToolsTest < Minitest::Test
  include DoctorExamination

  SUITES = { 'spec/a_spec.rb' => '', 'test/b_test.rb' => '' }.freeze
  NEEDS = { 'datadog-ci' => [], 'rspec-core' => [], 'minitest' => [], 'rspec' => %w[rspec-core] }.freeze
  HINT = "Run and Debug buttons once `gem 'minitest', require: false` is in the Gemfile"

  def test_datadog_ci_needs_a_line_for_each_framework
    status, report = examine(SUITES, named: %w[datadog-ci rspec], needs: NEEDS)

    assert_equal 1, status
    assert_includes report, 'bundle remove rspec'
    %w[rspec-core minitest].each do |gem|
      assert_includes report, "add `gem '#{gem}', require: false` to the Gemfile: Datadog CI looks for it"
    end
  end

  def test_the_lines_for_datadog_ci_stay_and_are_not_to_load_upstream
    lines = %w[rspec-core minitest]
    loaded = examine(SUITES, named: ['ddtrace', *lines], needs: NEEDS)
    kept = examine(SUITES, named: ['ddtrace', *lines], unrequired: lines, needs: NEEDS)

    assert_equal [1, 0], [loaded, kept].map(&:first)
    lines.each do |gem|
      assert_includes loaded.last, "add `require: false` to the line with gem '#{gem}'. Do not remove it: Datadog CI"
      assert_includes kept.last, "gem '#{gem}' stays for Datadog CI: tests use ours"
    end
  end

  def test_nothing_is_said_without_these_tools
    status, report = examine(SUITES, needs: NEEDS.except('datadog-ci', 'rspec'))

    assert_equal 0, status
    refute_match(/Datadog|Ruby LSP/, report)
  end

  # As good as it gets for an editor: a hint, not something to do.
  def test_the_ruby_lsp_needs_a_line_for_its_buttons
    tests = { 'test/test_a.rb' => '' }
    { [tests.merge('.vscode/settings.json' => ''), []] => true, [tests, %w[ruby-lsp]] => true, [tests, []] => false,
      [tests.merge('.vscode/settings.json' => '', 'bin/rails' => ''), []] => false,
      [{ 'spec/a_spec.rb' => '' }, %w[ruby-lsp]] => false }.each do |(files, named), hinted|
      status, report = examine(files, named: named)

      assert_equal [0, hinted], [status, report.include?(HINT)], report
    end
  end

  def test_the_line_for_the_ruby_lsp_stays
    status, report = examine({ 'test/test_a.rb' => '' }, named: %w[ruby-lsp minitest], unrequired: %w[minitest])

    assert_equal 0, status
    assert_includes report, "gem 'minitest' stays for the Ruby LSP: tests use ours"
  end
end
