# frozen_string_literal: true

require 'test_helper'
require_relative '../support/command'
require_relative '../support/executable'

class SimpleCovChangedLinesTest < Minitest::Test
  include CoverageExecutable

  # What the user has set for git does not change which lines these are, nor does a name that git has to quote or a
  # line that looks like the head of a file.
  def test_in_a_repository_with_settings
    in_directory('a.rb' => "1\n2\n3\n4\n5\n6\n", 'gone.rb' => "1\n") do |dir|
      git(dir, 'init', '--quiet', '--initial-branch=main')
      git(dir, 'add', '--all')
      git(dir, 'commit', '--quiet', '-m', 'first')
      git(dir, 'rm', '--quiet', 'gone.rb')
      write(dir, 'a.rb' => "1\n++ b/evil.rb\n3\n5\n6\n7 caf\xE9\n".b, "ta\tb \"ö\".rb" => "1\n")
      git(dir, 'add', '--all')
      write(dir, 'new ö.rb' => "1\n")
      expected = { 'a.rb' => [2, 6], "ta\tb \"ö\".rb" => [1], 'new ö.rb' => :all }

      assert_equal expected, changed_lines(dir)
      { 'color.ui' => 'always', 'diff.noprefix' => 'true', 'diff.mnemonicPrefix' => 'true', 'core.quotePath' => 'true',
        'diff.interHunkContext' => '9', 'diff.context' => '3', 'diff.external' => 'false' }
        .each { |name, value| git(dir, 'config', name, value) }

      assert_equal expected, changed_lines(dir)
    end
  end

  private

  def changed_lines(dir) = SimpleCov::CLI::ChangedLines.new(dir, 'main').to_h
end
