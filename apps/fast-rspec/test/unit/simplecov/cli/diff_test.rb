# frozen_string_literal: true

require 'test_helper'
require_relative '../support/command'

class SimpleCovDiffTest < Minitest::Test
  include CoverageCommand

  def entry(lines, branches = nil)
    more = { total_branches: 4, branches_covered_percent: branches } if branches
    { total_lines: 100, lines_covered_percent: lines, **more.to_h }
  end

  BEFORE = { '/lib/up.rb' => [50.0], 'lib/same.rb' => [50.0], 'lib/gone.rb' => [95.0], 'lib/mixed.rb' => [50.0, 50.0],
             'lib/noise.rb' => [50.004], 'lib/down.rb' => [90.0] }.freeze
  AFTER = { 'lib/up.rb' => [51.5], 'lib/same.rb' => [50.0], 'lib/new.rb' => [60.0], 'lib/mixed.rb' => [50.0, 25.0],
            'lib/noise.rb' => [50.0], 'lib/down.rb' => [70.0] }.freeze

  def with_two(before = BEFORE, after = AFTER)
    with_report(before.transform_values { |percents| entry(*percents) }) do |old|
      with_report(after.transform_values { |percents| entry(*percents) }) { |new| yield '--input', new, old }
    end
  end

  def test_what_has_changed_is_listed_with_the_worst_first
    with_two do |*files|
      assert_answer barred(<<~TEXT), 'diff', *files
        |  -95.00% lines  lib/gone.rb  (removed)
        |  -20.00% lines  lib/down.rb
        |    0.00% lines  -25.00% branches  lib/mixed.rb
        |  +  1.50% lines  lib/up.rb
        |  + 60.00% lines  lib/new.rb  (new file)
      TEXT
    end
  end

  def test_as_json
    with_two({ 'a.rb' => [50.0, 50.0] }, { 'a.rb' => [60.0, 25.0] }) do |*files|
      assert_equal [{ 'file' => 'a.rb', 'status' => 'changed', 'line_delta' => 10.0, 'branch_delta' => -25.0,
                      'method_delta' => 0.0 }], JSON.parse(simplecov('diff', *files, '--json').out)
    end
  end

  def test_only_large_changes
    with_two do |*files|
      out = simplecov('diff', *files, '--threshold', '25').out

      assert_equal %w[lib/gone.rb lib/mixed.rb lib/new.rb], out.scan(%r{lib/\S+})
      assert_equal out, simplecov('diff', *files, '--threshold', '-25').out
    end
  end

  # A file that is gone has nothing to test, and a criterion may fall where another one rises.
  def test_a_drop_fails_if_it_is_to
    { [{ 'a.rb' => [50.0] }, { 'a.rb' => [49.0] }] => 1, [{ 'a.rb' => [50.0, 50.0] }, { 'a.rb' => [60.0, 49.0] }] => 1,
      [{ 'a.rb' => [50.0] }, {}] => 0, [{ 'a.rb' => [50.0, 50.001] }, { 'a.rb' => [60.0, 50.0] }] => 0 }
      .each do |reports, status|
      with_two(*reports) do |*files|
        assert_equal status, simplecov('diff', *files, '--fail-on-drop').status
        assert_equal 0, simplecov('diff', *files).status
      end
    end
  end

  def test_nothing_to_compare
    with_two(BEFORE, BEFORE) do |*files|
      assert_answer "simplecov diff: no per-file coverage changes\n", 'diff', *files, '--fail-on-drop'
      assert_refused 'simplecov diff: missing baseline argument', 'diff', *files.first(2)
      assert_refused 'simplecov diff: nope.json not found', 'diff', *files.first(2), 'nope.json'
    end
  end
end
