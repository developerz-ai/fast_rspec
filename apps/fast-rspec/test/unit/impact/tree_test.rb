# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'
require 'fileutils'
require 'tmpdir'

class ImpactTreeTest < Minitest::Test
  Tree = FastRspec::Impact::Tree

  def test_the_projects_files_without_what_tools_and_tests_leave
    kept = %w[Gemfile .env .rspec app/a.rb config/locales/en.yml .github/ci.yml spec/fixtures/db/dump.sqlite3.txt
              lib/tmp/a.rb]
    left = %w[tmp/a log/test.log coverage/x storage/y .git/HEAD vendor/bundle/a.rb node_modules/a.js
              app/js/node_modules/b.js db/test.sqlite3 db/test.sqlite3-wal app/.a.rb.swp app/a.rb~ app/.#a.rb .DS_Store]
    in_project(*kept, *left) do |root|
      tree = Tree.new(root)

      assert_equal kept.sort, files(tree).sort
      assert_equal left.sort, (kept + left).select { |name| tree.left_out?(name) }.sort
    end
  end

  # Which tell by their time that a file in them is new or gone.
  def test_directories_are_among_them
    in_project('app/a.rb', 'tmp/b') do |root|
      found = []
      Tree.new(root).each { |path, name, stat| found << [path.delete_prefix(root), name] if stat.directory? }

      assert_equal [['', ''], ['/app', 'app/']], found
    end
  end

  def test_links_are_followed_out_of_the_project_only
    in_project('app/a.rb') do |root|
      in_project('shared.rb') do |other|
        File.symlink(other, File.join(root, 'other'))
        File.symlink(root, File.join(root, 'app/again'))
        File.symlink('nowhere', File.join(root, 'broken'))

        assert_equal %w[app/a.rb other/shared.rb], files(Tree.new(root)).sort
      end
    end
  end

  def test_what_is_part_of_the_project_elsewhere
    in_project('a.rb') do |root|
      in_project('b.rb') do |other|
        tree = Dir.chdir(root) { Tree.of_project(['a.rb', "#{root}/a.rb", "#{other}/b.rb", "#{other}/gone.rb"]) }

        assert_equal ["#{other}/b.rb"], tree.outside.grep(/\A#{Regexp.union(root, other)}/)
        assert_empty ['a.rb', "#{other}/b.rb"] - files(tree)
      end
    end
  end

  private

  def files(tree)
    [].tap { |names| tree.each { |_path, name, stat| names << name if stat.file? } }
  end

  def in_project(*files)
    Dir.mktmpdir do |dir|
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        FileUtils.touch(File.join(dir, file))
      end
      yield File.realpath(dir)
    end
  end
end
