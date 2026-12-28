# frozen_string_literal: true

require 'json'
require 'test_helper'
require_relative '../support/executable'

class SimpleCovMergeTest < Minitest::Test
  parallelize_me!
  include CoverageExecutable

  # A run of so many seconds ago, with the lines of lib/größe.rb.
  def resultset(dir, name, lines, ago: 0)
    JSON.generate(name => { coverage: { "#{dir}/lib/größe.rb" => { lines: lines } }, timestamp: Time.now.to_i - ago })
  end

  def in_project
    in_directory('lib/größe.rb' => "a\nb\n") do |dir|
      write(dir, 'a.json' => resultset(dir, 'RSpec', [1, 0]), 'b.json' => resultset(dir, 'Minitest', [2, 1], ago: 9999))
      yield dir
    end
  end

  def lines_in(file, dir)
    runs = JSON.parse(File.read(file, encoding: 'UTF-8'))
    runs.transform_values { |run| run.dig('coverage', "#{dir}/lib/größe.rb", 'lines') }
  end

  def test_one_result_of_several
    in_project do |dir|
      assert_equal ["simplecov merge: wrote coverage/.resultset.json\n", '', 0],
                   simplecov_in(dir, 'merge', 'a.json', 'b.json')
      assert_equal({ 'Minitest, RSpec' => [3, 1] }, lines_in("#{dir}/coverage/.resultset.json", dir))
      assert_equal %w[.resultset.json], Dir.children("#{dir}/coverage")
    end
  end

  def test_only_recent_ones
    in_project do |dir|
      options = %w[--honor-timeout -q --output out/all.json]
      out, err, status = simplecov_in(dir, 'merge', 'a.json', 'b.json', *options)

      assert_equal ['', 0], [out, status]
      assert_includes err, 'Excluded 1 result(s) older than merge_timeout (600s) from the merged report: Minitest.'
      assert_equal({ 'RSpec' => [1, 0] }, lines_in("#{dir}/out/all.json", dir))
    end
  end

  def test_nothing_is_written_for_a_look
    in_project do |dir|
      assert_equal ["simplecov merge: would write coverage/.resultset.json\n", '', 0],
                   simplecov_in(dir, 'merge', '--dry-run', 'a.json')
      refute_path_exists "#{dir}/coverage"
    end
  end

  def test_runs_of_the_same_name
    in_project do |dir|
      write(dir, 'c.json' => resultset(dir, 'RSpec', [0, 5]))
      warning = 'simplecov merge: warning — command_name "RSpec" appears in 2 input files (a.json, c.json); entries ' \
                "will be merged\n"

      assert_equal ['', warning, 0], simplecov_in(dir, 'merge', '-q', 'a.json', 'c.json')
      assert_equal({ 'RSpec' => [1, 5] }, lines_in("#{dir}/coverage/.resultset.json", dir))
    end
  end

  def test_files_that_are_no_results
    in_project do |dir|
      write(dir, 'empty.json' => '{}', 'broken.json' => '{', 'odd.json' => '{"RSpec":5}')
      { [] => /\Amissing input files$/, ['nope.json'] => /\Ainput file "nope\.json" not found$/,
        ['a.json', 'empty.json'] => /\Ainput file "empty\.json" has no resultset entries$/,
        ['broken.json'] => /\Ainput file "broken\.json" isn't valid JSON \(.+\)$/,
        ['lib'] => /\Ainput file "lib" cannot be read \(.+\)$/,
        ["a.json/b\nc"] => %r{\Ainput file "a\.json/b\\nc" cannot be read \(.+\)$},
        ['odd.json'] => /\Ano mergeable results in input files$/ }.each do |files, problem|
        out, err, status = simplecov_in(dir, 'merge', *files)

        assert_equal ['', 1], [out, status]
        assert_match problem, err.lines.last.delete_prefix('simplecov merge: ')
      end
    end
  end
end
