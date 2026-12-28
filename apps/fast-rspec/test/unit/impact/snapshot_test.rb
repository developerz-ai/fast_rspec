# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'
require 'fileutils'
require 'tmpdir'

class ImpactSnapshotTest < Minitest::Test
  Snapshot = FastRspec::Impact::Snapshot

  def test_only_content_counts
    in_project('a.rb') do |root|
      before = snapshot(root).digests
      FileUtils.touch(File.join(root, 'a.rb'), mtime: Time.now + 60)

      assert_equal before, snapshot(root).digests
      File.write(File.join(root, 'a.rb'), 'another')

      refute_equal before, snapshot(root).digests
    end
  end

  # Not read again if its times are the same. Those of a file that has just been written may not tell of the next edit.
  def test_an_edit_that_leaves_size_and_times_as_they_were
    in_project('old.rb', 'new.rb') do |root|
      times = { 'old.rb' => Time.now - 60, 'new.rb' => Time.now }.transform_keys { |name| File.join(root, name) }
      before, after = %w[a b].map do |content|
        times.each do |path, time|
          File.write(path, content)
          File.utime(time, time, path)
        end
        with_changes_at(times) { snapshot(root).tap(&:remember).digests }
      end

      assert_equal(%w[new.rb], before.keys.reject { |name| before[name] == after[name] })
    end
  end

  def test_what_a_file_was_can_be_kept
    in_project('a.rb', 'b.rb', 'c.rb') do |root|
      snapshot = snapshot(root)
      File.write(File.join(root, 'b.rb'), 'too late')
      snapshot.keep(%w[a.rb b.rb])
      %w[a.rb c.rb].each { |name| File.write(File.join(root, name), 'another') }

      assert_equal(['a.rb', 'too late', 'another', nil], %w[a.rb b.rb c.rb d.rb].map { |name| snapshot.read(name) })
      assert_equal([true, false], %w[a.rb b.rb].map { |name| snapshot.kept?(name) })
    end
  end

  def test_names_of_loaded_files
    in_project('app/a.rb') do |root|
      snapshot = snapshot(root)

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
        snapshot = snapshot(root, outside: [File.join(other, 'engine')])

        assert_equal ['a.rb', "#{other}/engine/lib/b.rb"], snapshot.digests.keys
        assert_equal "#{other}/c.rb", snapshot.name_of("#{other}/c.rb")
        assert_includes snapshot.digests, "#{other}/c.rb"
      end
    end
  end

  private

  # Which nobody can set.
  def with_changes_at(times, &)
    stat = File.method(:stat)
    File.stub(:stat, ->(path) { with_change_at(stat.call(path), times[path]) }, &)
  end

  def with_change_at(stat, time)
    stat.define_singleton_method(:ctime) { time } if time
    stat
  end

  def snapshot(root, **) = Snapshot.new(FastRspec::Impact::Tree.new(root, **))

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
