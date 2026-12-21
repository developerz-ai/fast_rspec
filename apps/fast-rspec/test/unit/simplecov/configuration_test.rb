# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/batteries/simplecov/namespace'

class SimpleCovConfigurationTest < Minitest::Test
  class Settings
    include SimpleCov::Configuration

    attr_accessor :running
  end

  def add_library_group = add_group('Library', 'lib')

  # Blocks see the test helper they are written in: its methods, variables and helpers.
  def test_blocks_keep_their_surroundings
    @name = 'before'
    settings = Settings.new
    settings.configure do
      command_name @name
      @name = 'after'
      add_library_group
      coverage_dir __dir__
    end

    assert_equal %w[before after], [settings.command_name, @name]
    assert_equal ['Library', __dir__], [*settings.groups.keys, settings.coverage_dir]
    assert_equal [], singleton_class.instance_methods(false)
  end

  def test_unknown_settings_raise
    Settings.new.configure { no_such_setting 1 }

    assert false, 'expected a NoMethodError'
  rescue NoMethodError => e
    assert_includes e.message, 'no_such_setting'
  end

  def test_filters_need_something_to_filter_with
    Settings.new.add_filter

    assert false, 'expected an ArgumentError'
  rescue ArgumentError => e
    assert_includes e.message, 'either a filter or a block'
  end
end

class SimpleCovKeyParserTest < Minitest::Test
  PARSER = SimpleCov::SourceFile::KeyParser

  def test_reads_back_what_inspect_wrote
    [[:then, 4, 6, 6, 6, 10], [:else, 0, 1, 2, 3, 4]].each do |key|
      assert_equal key, PARSER.parse_branch(key)
      assert_equal key, PARSER.parse_branch(key.to_s)
    end
    [['Foo', :bar?, 1, 2, 3, 4], ['#<Class:Foo::Bar>', :[]=, 1, 2, 3, 4],
     ['Foo', :'odd name', 1, 2, 3, 4]].each do |key|
      assert_equal key, PARSER.parse_method(key.to_s)
    end
  end

  def test_never_evaluates
    PARSER.parse_branch('[:then, exit!, 1, 1, 1, 1]')

    assert false, 'expected an ArgumentError'
  rescue ArgumentError => e
    assert_includes e.message, 'unreadable coverage key'
  end
end
