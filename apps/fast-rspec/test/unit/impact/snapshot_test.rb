# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'
require 'fileutils'
require 'tmpdir'

class ImpactSnapshotTest < Minitest::Test
  Snapshot = FastRspec::Impact::Snapshot

  def test_the_projects_files_without_what_tools_and_tests_leave
    kept = %w[Gemfile .env .rspec app/a.rb config/locales/en.yml .github/ci.yml spec/fixtures/db/dump.sqlite3.txt
              lib/tmp/a.rb]
    left = %w[tmp/a log/test.log coverage/x storage/y .git/HEAD vendor/bundle/a.rb node_modules/a.js
              app/js/node_modules/b.js db/test.sqlite3 db/test.sqlite3-wal app/.a.rb.swp app/a.rb~ app/.#a.rb .DS_Store]
    found = in_project(*kept, *left) { |root| Snapshot.new(root).digests.keys }

    assert_equal kept.sort, found.sort
  end

  def test_only_content_counts
    in_project('a.rb') do |root|
      before = Snapshot.new(root).digests
      FileUtils.touch(File.join(root, 'a.rb'), mtime: Time.now + 60)

      assert_equal before, Snapshot.new(root).digests
      File.write(File.join(root, 'a.rb'), 'another')

      refute_equal before, Snapshot.new(root).digests
    end
  end

  def test_links_are_followed_out_of_the_project_only
    in_project('app/a.rb') do |root|
      in_project('shared.rb') do |other|
        File.symlink(other, File.join(root, 'other'))
        File.symlink(root, File.join(root, 'app/again'))
        File.symlink('nowhere', File.join(root, 'broken'))

        assert_equal %w[app/a.rb other/shared.rb], Snapshot.new(root).digests.keys.sort
      end
    end
  end

  def test_names_of_loaded_files
    in_project('app/a.rb') do |root|
      snapshot = Snapshot.new(root)

      assert_equal 'app/a.rb', snapshot.name_of(File.join(root, 'app/a.rb'))
      # Written by a test, or an editor in the meantime.
      assert_equal 'app/new.rb', snapshot.name_of(File.join(root, 'app/new.rb'))
      [File.join(root, 'tmp/cache/a.rb'), File.join(RbConfig::CONFIG['rubylibdir'], 'set.rb'), '(eval at x:1)',
       '<internal:kernel>', File.join(Gem.dir, 'gems/a/lib/a.rb')].each do |path|
        assert_nil snapshot.name_of(path),
                   path
      end
    end
  end

  def test_files_outside_are_known_once_they_are_given_or_loaded
    in_project('a.rb') do |root|
      in_project('engine/lib/b.rb', 'engine/tmp/x', 'c.rb') do |other|
        snapshot = Snapshot.new(root, outside: [File.join(other, 'engine')])

        assert_equal ['a.rb', "#{other}/engine/lib/b.rb"], snapshot.digests.keys
        assert_equal "#{other}/c.rb", snapshot.name_of("#{other}/c.rb")
        assert_includes snapshot.digests, "#{other}/c.rb"
      end
    end
  end

  private

  def in_project(*files)
    Dir.mktmpdir do |dir|
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), file)
      end
      yield File.realpath(dir)
    end
  end
end
