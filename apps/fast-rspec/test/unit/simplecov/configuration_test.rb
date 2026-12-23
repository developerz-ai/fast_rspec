# frozen_string_literal: true

require 'test_helper'
require 'tempfile'
require 'fast_rspec/batteries/simplecov/namespace'

class SimpleCovConfigurationTest < Minitest::Test
  class Settings
    include SimpleCov::Configuration

    attr_accessor :running
  end

  def add_library_group = group('Library', 'lib')

  # A block runs as the settings and still reaches the methods around it, which reach the settings.
  def test_blocks_reach_the_methods_around_them
    settings = Settings.new
    configured = nil
    settings.configure do
      configured = self
      add_library_group
      coverage_dir __dir__
    end

    assert_same settings, configured
    assert_equal ['Library', __dir__], [*settings.groups.keys, settings.coverage_dir]
    assert_equal [], singleton_class.instance_methods(false)
  end

  def test_a_block_with_a_parameter_keeps_its_self
    settings = Settings.new
    @name = 'mine'
    settings.configure { |config| config.command_name @name }

    assert_equal 'mine', settings.command_name
  end

  # simplecov 1.3.2 runs it as the settings, too. A parameter, as above, is the way to a test helper's own.
  def test_a_block_without_a_parameter_does_not_see_the_instance_variables_around_it
    settings = Settings.new
    @floor = 90
    seen = :nothing
    settings.configure { minimum_coverage(seen = @floor) }

    assert_equal [nil, {}], [seen, settings.minimum_coverage]
    assert_equal({ line: 90 }, settings.configure { |config| config.minimum_coverage @floor }.minimum_coverage)
  end

  # Which finds the methods around the block with one of its own, for as long as the block runs.
  def test_a_method_missing_that_a_block_defines_stays
    settings = Settings.new
    settings.configure { define_singleton_method(:method_missing) { |name, *| name } }

    assert_equal :anything, settings.anything
  end

  def test_a_criterion_and_its_limits_in_one_place
    settings = Settings.new
    settings.coverage(:line, minimum: 90, maximum_drop: 5)
    settings.coverage(:branch) do
      minimum 80
      minimum 50, per: :file
      minimum 100, per: %r{app/models}
      minimum 70, per: group('Models')
      maximum_missed 3
    end

    assert_equal [{ line: 90, branch: 80 }, { line: 5 }], [settings.minimum_coverage, settings.maximum_coverage_drop]
    assert_equal [{ branch: 50 }, { %r{app/models} => { branch: 100 } }],
                 [settings.minimum_coverage_by_file, settings.minimum_coverage_by_file_overrides]
    assert_equal [{ 'Models' => { branch: 70 } }, { branch: 3 }],
                 [settings.minimum_coverage_by_group, settings.maximum_missed]
  end

  # simplecov 1.3.2 keeps the very Hash it gets, and makes one for each limit of a number.
  def test_an_expected_coverage_is_one_hash_for_both_limits
    limits = [{ line: 90 }, 90].map do |expected|
      settings = Settings.new
      settings.expected_coverage expected
      settings.coverage(:line) { minimum 80 }
      [settings.minimum_coverage, settings.maximum_coverage]
    end

    assert_equal [[{ line: 80 }, { line: 80 }], [{ line: 80 }, { line: 90 }]], limits
  end

  def test_an_expected_coverage_warns_of_the_minimum_first_as_simplecov_does
    _out, err = capture_io { Settings.new.expected_coverage 101 }

    assert_equal %w[minimum_coverage maximum_coverage], err.scan(/set for (\w+) is greater/).flatten
  end

  def test_a_limit_without_a_meaning_raises
    settings = Settings.new

    wrong = [-> { settings.coverage(:branch) { minimum 5, per: 7 } }, -> { settings.coverage(:line, smallest: 5) },
             -> { settings.minimum_coverage(method: 5) }, -> { settings.maximum_missed(line: nil) }]

    wrong.each { |setting| assert_raises(SimpleCov::ConfigurationError, &setting) }
    assert_equal [{}, {}, {}],
                 [settings.minimum_coverage, settings.minimum_coverage_by_file, settings.maximum_missed]
  end

  # Each once per place that uses it.
  def test_the_names_of_simplecov_0_work_and_say_what_replaces_them
    settings = Settings.new
    _out, err = capture_io do
      2.times { settings.add_filter 'vendor' }
      settings.add_group 'Library', 'lib'
      settings.use_merging false
      settings.enable_for_subprocesses true
      settings.track_files 'lib/*.rb'
      settings.minimum_coverage_by_file 90
    end

    assert_equal [2, 1, false, true, 'lib/*.rb', { line: 90 }],
                 [settings.filters.size, settings.groups.size, settings.merging, settings.merge_subprocesses,
                  settings.tracked_files, settings.minimum_coverage_by_file]
    assert_equal 6, err.scan(/^#{Regexp.escape(__FILE__)}:\d+:.*\[DEPRECATION\]/).size
    assert_includes err, '`SimpleCov.skip "vendor"`'
  end

  def test_an_unknown_setting_raises_where_it_was_written
    line = __LINE__ + 1
    error = assert_raises(NoMethodError) { Settings.new.configure { no_such_setting 1 } }

    assert_match(/no_such_setting/, error.message)
    assert_includes error.backtrace.first, "configuration_test.rb:#{line}"
  end

  def test_a_block_that_freezes_the_settings_still_raises_its_own_error
    error = assert_raises(RuntimeError) do
      Settings.new.configure do
        freeze
        raise 'its own'
      end
    end

    assert_equal 'its own', error.message
  end

  def test_filters_need_something_to_filter_with
    Settings.new.skip

    assert false, 'expected an ArgumentError'
  rescue ArgumentError => e
    assert_includes e.message, 'either a filter or a block'
  end
end

class SimpleCovFilterTest < Minitest::Test
  File = Struct.new(:project_filename)

  def test_a_string_is_a_whole_name
    assert_equal %w[lib/a.rb app/lib/a.rb], matching('lib', %w[lib/a.rb app/lib/a.rb library/a.rb])
    assert_equal %w[app/models/user.rb], matching('/app/models', %w[app/models/user.rb app/models_old/user.rb])
    assert_equal %w[a_helper.rb lib/b_helper.rb], matching('_helper.rb', %w[a_helper.rb lib/b_helper.rb helper.rb])
  end

  # simplecov 1.3.2 reads the argument of `add_filter` and `add_group` as that of `skip` and `group`. In
  # 0.22 it was any part of the path.
  def test_a_string_is_a_whole_name_under_the_old_names_too
    settings = SimpleCovConfigurationTest::Settings.new
    capture_io do
      settings.add_filter 'generated_'
      settings.add_group 'Generated', 'generated_'
    end
    paths = %w[lib/generated_client.rb lib/generated_/client.rb]

    [settings.filters.first, settings.groups['Generated']].each do |filter|
      assert_equal %w[lib/generated_/client.rb], matching(filter, paths)
    end
  end

  # Paths began with a slash in 0.22, and `add_filter %r{^/config/}` is in many a test helper.
  def test_a_pattern_anchored_at_a_slash_still_matches
    paths = %w[config/routes.rb lib/config/a.rb]

    [%r{^/config/}, %r{\A/config/}, %r{\Aconfig/}].each do |pattern|
      assert_equal %w[config/routes.rb], matching(pattern, paths)
    end
  end

  def test_globs_cover_a_directory_tree
    filter = SimpleCov::GlobFilter.new('{app,lib}/**/*.rb')

    assert_equal([true, true, false], %w[lib/a.rb app/b/c.rb test/a.rb].map { |path| filter.matches?(File.new(path)) })
  end

  private

  def matching(argument, paths)
    filter = SimpleCov::Filter.build_filter(argument)
    paths.select { |path| filter.matches?(File.new(path)) }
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

class SimpleCovBaselineTest < Minitest::Test
  # simplecov 1.3.2 does so: from then on the file may be below its percentage with that many misses.
  def test_raising_floors_gives_a_percentage_alone_the_misses_of_this_run
    first = ratchet({ percent: 90, missed: nil }, { percent: 80, missed: 2 })

    assert_equal [['a.rb'], { percent: 90, missed: 2 }], [first.tightened, floor(first)]

    second = ratchet(floor(first), { percent: 80, missed: 2 })

    assert_equal [['a.rb'], [], { percent: 90, missed: 2 }], [second.unchanged, second.regressed, floor(second)]
  end

  private

  def ratchet(floor, reached)
    baseline = SimpleCov::Baseline.new('a.rb' => { line: SimpleCov::Baseline::Floor.new(**floor) })
    baseline.ratchet('a.rb' => { line: reached })
  end

  def floor(outcome) = outcome.baseline.floor_for('a.rb', :line).to_h
end

# People edit the baseline file by hand.
class SimpleCovBaselineFileTest < Minitest::Test
  def test_a_floor_is_a_number_or_a_percent_with_what_may_be_missed
    entries = read("a.rb: 40\nb.rb:\n  lines: 41.2\n  branches: { percent: 50, missed: 3 }\n").entries
    floors = entries.transform_values { |criteria| criteria.transform_values { |floor| floor.to_h.values } }

    assert_equal({ 'a.rb' => { line: [40, nil] }, 'b.rb' => { line: [41.2, nil], branch: [50, 3] } }, floors)
  end

  def test_anything_else_is_named
    { "a.rb:\n  lines:\n    - 41.2\n" => 'floor for a.rb needs a numeric percent',
      "a.rb:\n  files: 3\n" => 'unknown criterion "files" for a.rb', "- a.rb\n" => 'must map file paths to floors' }
      .each do |text, problem|
      error = assert_raises(SimpleCov::ConfigurationError) { read(text) }

      assert_includes error.message, problem
    end
  end

  private

  def read(text)
    Tempfile.create('baseline') do |file|
      File.write(file.path, text)
      SimpleCov::Baseline.read_if_exists(file.path)
    end
  end
end
