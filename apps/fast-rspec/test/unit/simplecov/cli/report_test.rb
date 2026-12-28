# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require 'fast_rspec/batteries/simplecov/color'
require_relative '../support/command'

# `report`, `coverage` and `show`: what a report says of everything, and of one file.
class SimpleCovReportTest < Minitest::Test
  include CoverageCommand

  TOTALS = {
    total: { lines: { covered: 8, missed: 1, total: 9, percent: 88.88888888888889, strength: 1.0 },
             branches: { covered: 0, total: 0, percent: 100.0 } },
    groups: { 'Modelle' => { lines: { covered: 1, total: 1, percent: 100.0 } },
              'All Files' => { methods: { covered: 1, total: 4, percent: 25.0 } } }
  }.freeze

  def test_the_totals_and_those_of_each_group
    with_report({}, TOTALS) do |path|
      assert_answer <<~TEXT, 'report', '--input', path
        All Files
          Line:   88.89% (8 / 9)

        Modelle
          Line:   100.00% (1 / 1)

        All Files (group)
          Method: 25.00% (1 / 4)

      TEXT
    end
  end

  def test_the_totals_as_json
    numbers = ->(percent, covered, total) { { 'percent' => percent, 'covered' => covered, 'total' => total } }

    with_report({}, TOTALS) do |path|
      assert_equal({ 'total' => { 'lines' => numbers[88.88888888888889, 8, 9] },
                     'groups' => { 'Modelle' => { 'lines' => numbers[100.0, 1, 1] },
                                   'All Files' => { 'methods' => numbers[25.0, 1, 4] } } },
                   JSON.parse(simplecov('report', '--input', path, '--json').out))
    end
  end

  def test_totals_that_are_none
    { { total: [] } => '"total" must be an object',
      { groups: { 'Models' => 5 } } => '"groups" must be an object of objects' }.each do |document, problem|
      with_report({}, document) do |path|
        assert_refused %(simplecov report: input file "#{path}" isn't valid JSON (#{problem})),
                       'report', '--input', path
      end
    end
  end

  def test_one_file
    branches = { total_branches: 2, covered_branches: 1, branches_covered_percent: 50.0 }
    with_report('lib/größe.rb' => entry_of([1, 0, nil], **branches)) do |path|
      ['lib/größe.rb', 'größe.rb'].each do |file|
        assert_answer "lib/größe.rb\n  Line:   50.00% (1 / 2)\n  Branch: 50.00% (1 / 2)\n",
                      'coverage', '--input', path, file
      end
      out = simplecov('coverage', '--input', path, '--json', 'größe.rb').out

      assert_equal JSON.parse(File.read(path, encoding: 'UTF-8'))['coverage'], JSON.parse(out)
    end
  end

  def test_a_path_has_to_name_one_file
    with_report('lib/user.rb' => [1], 'app/user.rb' => [1], 'superuser.rb' => 'junk') do |path|
      { 'user.rb' => "user.rb matches 2 files in #{path}: app/user.rb, lib/user.rb (use a longer path to pick one)",
        'ser.rb' => "no entry for ser.rb in #{path}",
        'superuser.rb' => %(input file "#{path}" isn't valid JSON (entry for superuser.rb must be an object)) }
        .each do |file, problem|
        assert_refused "simplecov coverage: #{problem}", 'coverage', '--input', path, file
        assert_refused "simplecov show: #{problem}", 'show', '--input', path, file
      end
    end
  end

  def test_without_a_path
    assert_refused 'simplecov coverage: missing file argument', 'coverage'
    assert_refused 'simplecov show: missing path (annotating needs one file; --uncovered-only sweeps the whole ' \
                   'project)', 'show'
  end

  SHOWN = {
    source: ['def größe', '  1 if x', '', 'end'], lines: [12, 0, nil, nil],
    branches: [{ report_line: 2, coverage: 0 }], methods: [{ start_line: 1, coverage: 0 }]
  }.freeze

  def test_the_source_with_what_never_ran
    with_report('lib/a.rb' => SHOWN) do |path|
      assert_answer <<~TEXT, 'show', '--input', path, 'a.rb'
        1  12  def größe
               ^ method missed
        2   0    1 if x
               ^ missed, branch missed
        3
        4      end
      TEXT
    end
  end

  def test_only_what_never_ran
    with_report('b.rb' => [1, 0, 0, nil, 0], 'full.rb' => [1], 'a.rb' => SHOWN) do |path|
      assert_answer "a.rb:2\nb.rb:2-3,5\n", 'show', '--input', path, '--uncovered-only'
      assert_equal Answer.new(0, '', "simplecov show: nothing uncovered in full.rb\n"),
                   simplecov('show', '--input', path, '--uncovered-only', 'full.rb')
      assert_equal [{ 'path' => 'a.rb', 'missed' => [2] }, { 'path' => 'b.rb', 'missed' => [2, 3, 5] }],
                   JSON.parse(simplecov('show', '--input', path, '--json').out)
    end
  end

  def test_one_file_as_json
    with_report('lib/a.rb' => SHOWN) do |path|
      assert_equal({ 'path' => 'a.rb', 'missed' => [2],
                     'lines' => [{ 'number' => 1, 'hits' => 12 }, { 'number' => 2, 'hits' => 0 }],
                     'markers' => { '2' => ['missed', 'branch missed'], '1' => ['method missed'] } },
                   JSON.parse(simplecov('show', '--input', path, '--json', 'a.rb').out))
    end
  end

  # With `source_in_json false`.
  def test_the_source_is_read_from_the_file_unless_that_has_changed
    with_report do |path|
      file = "#{File.dirname(path)}/größe.rb"
      File.write(path, JSON.generate(coverage: { file => { lines: [1, 0] } }))
      problem = "simplecov show: no source for #{file} in #{path} and no file at #{file}, regenerate the report with " \
                '`source_in_json true`'

      assert_refused problem, 'show', '--input', path, file
      File.binwrite(file, "größe\ngr\xF6\xDFe\n".b)

      assert_answer "1  1  größe\n2  0  gr\uFFFD\uFFFDe\n      ^ missed\n", 'show', '--input', path, file
      File.write(file, "one\n")

      assert_refused "simplecov show: #{file} has changed since the report (1 lines now, 2 recorded), regenerate " \
                     'the report', 'show', '--input', path, file
    end
  end

  # Nothing in this process has a terminal.
  def test_colours
    red, yellow, green = [31, 33, 32].map { |code| ->(text) { "\e[#{code}m#{text}\e[0m" } }
    with_report({ 'a.rb' => { **SHOWN, lines_covered_percent: 80.0, total_lines: 2, covered_lines: 1 } }) do |path|
      SimpleCov::Color.stub(:enabled?, true) do
        assert_answer "#{yellow['80.00%'.rjust(7)]}  1/2  a.rb\n", 'uncovered', '--input', path
        assert_equal ["1  #{green['12']}  def größe\n", "       #{red['^ method missed']}\n"],
                     simplecov('show', '--input', path, 'a.rb').out.lines.first(2)
        assert_answer " 80.00%  1/2  a.rb\n", 'uncovered', '--input', path, '--no-color'
      end
    end
  end
end
