# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'
require_relative '../public/copy'
require_relative '../public/project'
require_relative '../public/results'

# What `bin/try` compares, and what it reads from projects.yml.
class PublicSuitesTest < Minitest::Test
  def test_the_same_results_have_no_differences
    assert_empty results(['a', 'passed', ''], %w[b failed no]).differences(
      results(%w[b failed no], ['a', 'passed', ''])
    )
  end

  def test_names_each_test_that_is_not_the_same
    before = results(['a', 'passed', ''], %w[b failed no], ['c', 'passed', ''], %w[d failed x])
    after = results(%w[a failed why], %w[b failed no], %w[d failed y], ['e', 'passed', ''])

    assert_equal <<~TEXT.chomp, before.differences(after).join("\n")
      a: passed, then failed
            why
      c: gone
      d: failed with another message
            x
            y
      e: new
    TEXT
  end

  def test_a_test_of_a_repeated_name_that_got_lost_shows
    assert_equal 1, results(['a', 'passed', ''], ['a', 'passed', '']).differences(results(['a', 'passed', ''])).size
  end

  def test_what_differs_between_any_two_runs_does_not_count
    before = results(['a', 'failed', '#<Post:0x00007f1a2b3c4d5e> in /one/spec took 1.2 seconds'], root: '/one')
    after = results(['a', 'failed', '#<Post:0x00007f9988776655> in /two/spec took 0.9 seconds'], root: '/two')

    assert_empty before.differences(after)
  end

  def test_leaves_out_what_is_known
    after = results(['clock a', 'failed', ''], ['b', 'failed', ''])

    assert_equal ['b: passed, then failed'],
                 results(['clock a', 'passed', ''], ['b', 'passed', '']).differences(after, known: [/\Aclock/])
  end

  def test_errors_outside_of_the_tests_count
    before = PublicSuites::Results.new([], root: '/one')
    after = PublicSuites::Results.new([], root: '/one', outside: 2)

    assert_equal ['errors outside of the tests: 0, then 2'], before.differences(after)
  end

  def test_records_what_minitest_reports
    Dir.mktmpdir do |directory|
      record = File.join(directory, 'record.json')
      test = File.join(directory, 'some_test.rb')
      File.write(test, <<~RUBY)
        require 'minitest/autorun'
        class SomeTest < Minitest::Test
          def test_good = assert(true)
          def test_bad = flunk('no')
          def test_later = skip('later')
        end
      RUBY
      recorder = File.expand_path('../public/recorder.rb', __dir__)
      system({ 'TRY_RECORD' => record, 'RUBYOPT' => "-r#{recorder}", 'FAST_RSPEC_WORKERS' => '1' },
             RbConfig.ruby, '-Ilib', 'exe/minitest', test, out: File::NULL)
      recorded = PublicSuites::Results.of_minitest(record, root: directory)

      assert_equal [%w[SomeTest#test_bad SomeTest#test_good SomeTest#test_later], ['SomeTest#test_bad']],
                   [recorded.names.sort, recorded.failed]
    end
  end

  def test_projects_are_pinned_and_have_what_a_trial_needs
    projects = PublicSuites::Project.all

    assert_empty(projects.reject { |project| project.sha.match?(/\A\h{40}\z/) }.map(&:name))
    assert_empty(projects.flat_map(&:services) - PublicSuites::Copy::IMAGES.keys)
    assert_equal projects.map(&:name).uniq, projects.map(&:name)
  end

  def test_a_command_that_yaml_takes_for_something_else_is_a_mistake
    error = assert_raises(ArgumentError) { PublicSuites::Project.new('a', 'setup' => [{ 'echo exclusive' => true }]) }

    assert_match(/quote it/, error.message)
  end

  def test_how_a_project_runs_its_suite_in_parallel_itself
    entry = { 'parallel' => 'env WORKERS=%<workers>d rake' }

    assert_equal %w[env WORKERS=8 rake], PublicSuites::Project.new('a', entry).parallel(8)
    assert_nil PublicSuites::Project.new('a', {}).parallel(8)
  end

  def test_an_unknown_key_is_a_mistake
    error = assert_raises(ArgumentError) { PublicSuites::Project.new('x', { 'comand' => 'rspec' }) }

    assert_match(/unknown comand/, error.message)
  end

  private

  def results(*tests, root: '/one') = PublicSuites::Results.new(tests, root: root)
end
