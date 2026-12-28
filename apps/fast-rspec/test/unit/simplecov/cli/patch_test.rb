# frozen_string_literal: true

require 'json'
require 'test_helper'
require_relative '../support/executable'

# Each repository has a branch `feature`, which begins at `main`.
class SimpleCovPatchTest < Minitest::Test
  parallelize_me!
  include CoverageExecutable

  BEFORE = { 'lib/a.rb' => "a\nb\nc\nd\n", 'lib/old name.rb' => "x\ny\nz\n", 'lib/gone.rb' => "x\n" }.freeze
  AFTER = { 'lib/a.rb' => "a\nB\nB2\nc\nd\ne\n", 'lib/größe name.rb' => "x\ny\nz\nnew\n", 'app/b.rb' => "x\n" }.freeze
  REPORT = {
    'lib/a.rb' => { lines: [1, 0, 0, 1, 1, 1],
                    branches: [{ report_line: 2, coverage: 0 }, { report_line: 3, coverage: 2 },
                               { report_line: 5, coverage: 0 }] },
    'lib/größe name.rb' => { lines: [1, 0, 1, 1] }, 'app/b.rb' => { lines: [nil] }, 'lib/late.rb' => { lines: [1, 0] },
    'lib/gone.rb' => { lines: [0] }
  }.freeze

  # The file lib/late.rb is not committed.
  def in_repository(report = REPORT)
    in_directory(BEFORE) do |dir|
      git(dir, 'init', '--quiet', '--initial-branch=main')
      commit(dir)
      git(dir, 'checkout', '--quiet', '-b', 'feature')
      git(dir, 'mv', 'lib/old name.rb', 'lib/größe name.rb')
      git(dir, 'rm', '--quiet', 'lib/gone.rb')
      write(dir, AFTER)
      commit(dir)
      write(dir, 'lib/late.rb' => "x\ny\n", 'coverage/coverage.json' => JSON.generate(coverage: report),
                 '.git/info/exclude' => 'coverage')
      yield dir
    end
  end

  def commit(dir)
    git(dir, 'add', '--all')
    git(dir, 'commit', '--quiet', '-m', 'change')
  end

  ROWS = <<~TEXT.gsub(/^\|/, '')
    |   33.33% (1/3) lines   50.00% (1/2) branches  lib/a.rb  missing 2-3  branch 2
    |   50.00% (1/2) lines  lib/late.rb  missing 2
    |   75.00% (3/4) lines  lib/größe name.rb  missing 2
    |  Patch coverage:  55.56% (5/9) lines,  50.00% (1/2) branches
  TEXT

  def test_the_lines_of_a_change
    in_repository do |dir|
      assert_equal [ROWS, '', 0], simplecov_in(dir, 'patch')
      assert_equal [ROWS, '', 0], simplecov_in("#{dir}/lib", 'patch', '--input', '../coverage/coverage.json')
    end
  end

  # Of lines and branches both.
  def test_a_minimum
    in_repository do |dir|
      assert_equal [ROWS, '', 1], simplecov_in(dir, 'patch', '--base', 'main', '--minimum', '55')
      assert_equal [ROWS, '', 0], simplecov_in(dir, 'patch', '--minimum', '50')
    end
  end

  def test_other_forms
    in_repository do |dir|
      renamed, = simplecov_in(dir, 'patch', '--find-renames', '--annotate', 'github')

      assert_equal <<~TEXT, renamed
        ::warning file=lib/a.rb,line=2,endLine=3::Not covered by tests
        ::warning file=lib/a.rb,line=2,endLine=2::Branch not covered by tests
        ::warning file=lib/late.rb,line=2,endLine=2::Not covered by tests
      TEXT
      rows = JSON.parse(simplecov_in(dir, 'patch', '--json').first)

      assert_equal(['lib/a.rb', 'lib/größe name.rb', 'lib/late.rb'], rows.map { |row| row['file'] })
      assert_equal({ 'covered' => 1, 'relevant' => 3, 'missing' => [2, 3], 'percent' => 33.33 }, rows.first['line'])
    end
  end

  def test_a_report_that_is_older_than_the_change
    in_repository('lib/a.rb' => { lines: [1] }) do |dir|
      assert_equal ["simplecov patch: no coverable lines changed\n",
                    'simplecov patch: lib/a.rb changed beyond the 1-line entry in the report ' \
                    "(is the report stale? regenerate it and rerun)\n", 0], simplecov_in(dir, 'patch', '--minimum', '9')
    end
  end

  def test_what_git_cannot_answer
    in_repository do |dir|
      { '--base=nope' => /\Asimplecov patch: could not run `git diff` against "nope" \(fatal: .*nope.*\)\n\z/,
        '--base=-x' => /against "-x" \(a ref cannot begin with "-"\)\n\z/,
        'feature' => /unexpected argument "feature" \(did you mean `--base feature`\?\)\n\z/ }.each do |option, problem|
        out, err, status = simplecov_in(dir, 'patch', option)

        assert_equal ['', 1], [out, status]
        assert_match problem, err
      end
    end
  end

  def test_without_a_repository
    in_directory('coverage/coverage.json' => '{}') do |dir|
      assert_equal ['', 'simplecov patch: could not run `git diff` against "main" (is this a git working tree, and ' \
                        "does the ref exist?)\n", 1],
                   simplecov_in(dir, 'patch', env: { 'GIT_CEILING_DIRECTORIES' => File.dirname(dir) })
    end
  end
end
