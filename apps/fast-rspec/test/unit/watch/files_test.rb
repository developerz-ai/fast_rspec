# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/watch'
require 'fileutils'
require 'tmpdir'

class WatchFilesTest < Minitest::Test
  Files = FastRspec::Watch::Files

  def test_what_is_saved_new_or_gone_is_noticed_once
    in_project('lib/a.rb', 'lib/b.rb', 'log/x') do |files|
      assert_empty files.changed
      save('lib/a.rb')

      assert_equal [%w[lib/a.rb], []], [files.changed, files.changed]
      FileUtils.mkdir('app')
      save('app/new.rb')
      File.delete('lib/b.rb')

      assert_equal [%w[app/new.rb lib/b.rb], []], [files.changed.sort, files.changed]
    end
  end

  # An editor may replace the file by one that is older.
  def test_any_other_time_counts
    in_project('a.rb') do |files|
      save('a.rb', -3600)

      assert_equal %w[a.rb], files.changed
    end
  end

  def test_what_is_left_out_does_not_count
    in_project('lib/a.rb', 'log/x') do |files|
      save('log/x')
      save('lib/.a.rb.swp')

      assert_empty files.changed
    end
  end

  # All of them get their turn, and one that has been saved is looked at every time from then on.
  def test_with_many_files_it_takes_a_few_looks
    names = Array.new(Files::RECENT + (Files::OTHERS * 2)) { |i| format('f%04d', i) }
    in_project(*names) do |files|
      late = files.instance_variable_get(:@others).last.last
      save(late)
      looks = Array.new(4) { files.changed }

      assert_equal [File.basename(late)], looks.sum([])
      save(late, 120)

      assert_equal [File.basename(late)], files.changed
    end
  end

  def test_files_outside_of_the_project
    Dir.mktmpdir do |dir|
      other = File.join(File.realpath(dir), 'b.rb')
      FileUtils.touch(other)
      in_project('a.rb', outside: [other]) do |files|
        save(other)

        assert_equal [other], files.changed
      end
    end
  end

  private

  # A second or more from now, however coarse the clock of the file system.
  def save(file, seconds = 60) = FileUtils.touch(file, mtime: Time.now + seconds)

  def in_project(*files, outside: [])
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        files.each do |file|
          FileUtils.mkdir_p(File.dirname(file))
          FileUtils.touch(file)
        end
        yield Files.new(FastRspec::Impact::Tree.new(Dir.pwd, outside: outside))
      end
    end
  end
end
