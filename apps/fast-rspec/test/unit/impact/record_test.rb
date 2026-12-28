# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'
require 'tmpdir'

class ImpactRecordTest < Minitest::Test
  Record = FastRspec::Impact::Record

  def test_what_is_saved_comes_back
    in_file do |path|
      record.save(path)
      loaded = Record.load(path)

      %i[files outlines outputs groups].each { |part| assert_equal record.public_send(part), loaded.public_send(part) }
      assert_equal [path], Dir["#{path}*"]
    end
  end

  # Half a record would have tests skipped.
  def test_a_damaged_one_is_none
    in_file do |path|
      record.save(path)
      content = File.binread(path)
      [content[0..-2], content.sub('app/a.rb', 'app/b.rb'), content.sub(FastRspec::VERSION, '0.0.1'), '', "\xFF\n\n",
       content.lines.first].each do |damaged|
        File.binwrite(path, damaged)

        assert_empty Record.load(path).groups
      end
    end
  end

  def test_there_may_be_none
    in_file { |path| assert_empty Record.load(path).files }
    assert_empty Record.load(nil).files
  end

  def test_a_link_in_the_way_is_not_followed
    in_file do |path|
      File.write("#{path}.theirs", 'kept')
      File.symlink("#{path}.theirs", "#{path}.#{Process.pid}")
      record.save(path)

      assert_equal 'kept', File.read("#{path}.theirs")
      assert_equal record.files, Record.load(path).files
    end
  end

  # New since the run began, so that the next one takes them for new.
  def test_files_that_are_not_among_the_known_are_dropped
    in_file do |path|
      stray = Record.new(files: { 'a' => '1' },
                         groups: [Record::Group.new('a', '1', '', { 'b' => true }, Set['a', 'c'], true)])
      stray.save(path)
      group = Record.load(path).groups.first

      assert_equal [{}, Set['a']], [group.home, group.own]
    end
  end

  private

  def record
    home = { 'spec/a_spec.rb' => false, 'config/a.yml' => true }
    groups = [Record::Group.new('spec/a_spec.rb', '1', '-t slow', home, Set['spec/a_spec.rb', 'app/a.rb'], true),
              Record::Group.new('spec/a_spec.rb', '2', '', home, Set['app/a.rb'], false),
              Record::Group.new('spec/b_spec.rb', '', '', nil, Set[], true)]
    Record.new(files: { 'spec/a_spec.rb' => '1', 'app/a.rb' => '2', 'config/a.yml' => '' },
               outlines: { 'spec/a_spec.rb' => ['3', [4], ['spec_helper']] }, outputs: ['spec/examples.txt'],
               groups: groups)
  end

  def in_file = Dir.mktmpdir { |dir| yield File.join(dir, 'changed') }
end
