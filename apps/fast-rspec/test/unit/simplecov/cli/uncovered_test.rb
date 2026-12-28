# frozen_string_literal: true

require 'test_helper'
require_relative '../support/command'

class SimpleCovUncoveredTest < Minitest::Test
  include CoverageCommand

  BRANCHES = { total_branches: 4, covered_branches: 2, branches_covered_percent: 50.0,
               branches: [{ report_line: 7, coverage: 0 }, { start_line: 2, coverage: 0 },
                          { report_line: 7, coverage: 0 }, { report_line: 3, coverage: 1 },
                          { report_line: 4, coverage: 'ignored' }] }.freeze
  METHODS = { total_methods: 3, covered_methods: 2, methods_covered_percent: 66.66666666666667,
              methods: [{ start_line: 9, coverage: 0 }, { start_line: 1, coverage: 2 }] }.freeze

  def files
    { 'lib/half.rb' => entry_of([1, 0, 0, nil, 0, 1, 1], **BRANCHES), 'lib/full.rb' => entry_of([1, nil]),
      'lib/größe.rb' => entry_of([0, 1, 1], **METHODS), 'lib/nothing.rb' => entry_of([nil]) }
  end

  def test_the_worst_files_come_first
    with_report(files) do |path|
      assert_answer barred(<<~TEXT), 'uncovered', '--input', path
        | 50.00%  3/6  lib/half.rb
        | 66.67%  2/3  lib/größe.rb
      TEXT
    end
  end

  def test_with_the_lines_that_never_ran
    with_report(files) do |path|
      { 'line' => " 50.00%  3/6  lib/half.rb  missing 2-3,5\n 66.67%  2/3  lib/größe.rb  missing 1\n",
        'branch' => " 50.00%  2/4  lib/half.rb  missing 2,7\n",
        'method' => " 66.67%  2/3  lib/größe.rb  missing 9\n" }.each do |criterion, rows|
        assert_answer rows, 'uncovered', '--input', path, '--missing', '--criterion', criterion
      end
    end
  end

  def test_fewer_of_them
    with_report(files) do |path|
      [%w[--top 1], %w[--threshold 60], %w[--threshold 50.1]].each do |options|
        assert_answer " 50.00%  3/6  lib/half.rb\n", 'uncovered', '--input', path, *options
      end
      assert_answer "simplecov uncovered: nothing to report\n", 'uncovered', '--input', path, '--threshold', '50'
    end
  end

  def test_ten_unless_told_otherwise
    with_report((1..12).to_h { |number| ["lib/#{number}.rb", [0]] }) do |path|
      assert_equal 10, simplecov('uncovered', '--input', path).out.lines.size
    end
  end

  def test_as_json
    with_report(files) do |path|
      row = { 'file' => 'lib/half.rb', 'percent' => 50.0, 'covered' => 3, 'total' => 6 }
      { [] => row, %w[--missing] => row.merge('missing' => [2, 3, 5]) }.each do |options, expected|
        out = simplecov('uncovered', '--input', path, '--json', '--top', '1', *options).out

        assert_equal "#{JSON.pretty_generate([expected])}\n", out
      end
      assert_answer "[]\n", 'uncovered', '--input', path, '--json', '--threshold', '0'
    end
  end

  def test_options_that_make_no_sense
    { %w[--criterion lines] => 'unknown --criterion :lines (expected line, branch, or method)',
      %w[--top -1] => 'invalid argument: --top must not be negative (run `simplecov help` for usage)',
      %w[--annotate jenkins] => 'unknown --annotate "jenkins" (expected github, gitlab, rdjson, azure, teamcity, ' \
                                'or buildkite)',
      %w[--annotate github --json] => 'cannot combine --annotate with --json' }.each do |options, problem|
      assert_refused "simplecov uncovered: #{problem}", 'uncovered', *options
    end
  end

  # Reports that other tools have written.
  def test_what_is_not_as_it_should_be_does_not_count
    odd = { 'junk.rb' => 'junk', 'empty.rb' => {}, 'text.rb' => { total_lines: '4 lines', covered_lines: '1' },
            'lines.rb' => { total_lines: 2, covered_lines: 1.0, lines_covered_percent: '50.5', lines: 'none' } }

    with_report(odd) do |path|
      assert_answer "  0.00%  1/4  text.rb\n 50.50%  1/2  lines.rb\n", 'uncovered', '--input', path, '--missing'
    end
  end
end
