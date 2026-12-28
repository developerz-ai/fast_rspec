# frozen_string_literal: true

require 'digest'
require 'test_helper'
require_relative '../support/command'

# What a CI system reads. As in Grape's workflow: `simplecov uncovered --annotate github --criterion branch`.
class SimpleCovAnnotationsTest < Minitest::Test
  include CoverageCommand

  BRANCH = { total_branches: 1, covered_branches: 0, branches_covered_percent: 0.0,
             branches: [{ report_line: 3, coverage: 0 }] }.freeze

  def annotations(kind, *options, files: { 'lib/a.rb' => entry_of([1, 0, 0, nil, 0], **BRANCH) })
    with_report(files) do |path|
      answer = simplecov('uncovered', '--input', path, '--annotate', kind, *options)

      assert_equal [0, ''], [answer.status, answer.err]
      answer.out
    end
  end

  def test_github
    assert_equal <<~TEXT, annotations('github')
      ::warning file=lib/a.rb,line=2,endLine=3::Not covered by tests
      ::warning file=lib/a.rb,line=5,endLine=5::Not covered by tests
    TEXT
    assert_equal "::warning file=lib/a.rb,line=3,endLine=3::Branch not covered by tests\n",
                 annotations('github', '--criterion', 'branch')
  end

  def test_gitlab
    first, second = JSON.parse(annotations('gitlab'))

    assert_equal({ 'description' => 'Not covered by tests', 'check_name' => 'coverage',
                   'fingerprint' => Digest::SHA256.hexdigest('lib/a.rb:2-3:line'), 'severity' => 'minor',
                   'location' => { 'path' => 'lib/a.rb', 'lines' => { 'begin' => 2, 'end' => 3 } } }, first)
    assert_equal({ 'begin' => 5, 'end' => 5 }, second.dig('location', 'lines'))
  end

  def test_rdjson
    result = JSON.parse(annotations('rdjson', '--top', '1'))

    assert_equal %w[simplecov WARNING], [result.dig('source', 'name'), result['severity']]
    assert_equal({ 'message' => 'Not covered by tests', 'severity' => 'WARNING', 'code' => { 'value' => 'line' },
                   'location' => { 'path' => 'lib/a.rb',
                                   'range' => { 'start' => { 'line' => 2 }, 'end' => { 'line' => 3 } } } },
                 result['diagnostics'].first)
  end

  def test_azure
    assert_equal <<~TEXT, annotations('azure')
      ##vso[task.logissue type=warning;sourcepath=lib/a.rb;linenumber=2]Not covered by tests (lines 2-3)
      ##vso[task.logissue type=warning;sourcepath=lib/a.rb;linenumber=5]Not covered by tests
    TEXT
  end

  def test_teamcity
    assert_equal <<~TEXT, annotations('teamcity')
      ##teamcity[inspectionType id='simplecov.line' name='Not covered by tests' description='Lines the tests never executed' category='Code coverage']
      ##teamcity[inspection typeId='simplecov.line' message='Not covered by tests (lines 2-3)' file='lib/a.rb' line='2' SEVERITY='WARNING']
      ##teamcity[inspection typeId='simplecov.line' message='Not covered by tests' file='lib/a.rb' line='5' SEVERITY='WARNING']
    TEXT
  end

  def test_buildkite
    assert_equal "#### Not covered by tests\n- `lib/a.rb:2-3`\n- `lib/a.rb:5`\n", annotations('buildkite')
  end

  # GitLab and reviewdog read a file that has to be there.
  def test_nothing_to_say
    %w[github azure teamcity buildkite].each { |kind| assert_empty annotations(kind, '--threshold', '0') }

    assert_equal "[]\n", annotations('gitlab', '--threshold', '0')
    assert_empty JSON.parse(annotations('rdjson', '--threshold', '0'))['diagnostics']
  end

  # Else the name of a file could end a command and begin another one.
  def test_a_name_cannot_break_out
    files = { "a\r\n,:%;]'|[.rb" => [0] }

    { 'github' => "file=a%0D%0A%2C%3A%25;]'|[.rb,", 'azure' => "sourcepath=a%0D%0A,:%AZP25%3B%5D'|[.rb;",
      'teamcity' => "file='a|r|n,:%;|]|'|||[.rb'" }.each do |kind, name|
      assert_includes annotations(kind, files: files), name
    end
  end

  def test_paths_are_those_of_the_project
    assert_includes annotations('github', files: { File.expand_path('lib/a.rb') => [0] }), 'file=lib/a.rb,'
  end
end
