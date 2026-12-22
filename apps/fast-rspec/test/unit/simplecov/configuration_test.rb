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

  def test_dsl_preserves_a_method_missing_defined_during_configuration
    settings = Settings.new
    settings.configure do
      define_singleton_method(:method_missing) { |_name, *_args| :custom }
    end

    assert_equal :custom, settings.unknown_setting
  end

  def test_dsl_does_not_swallow_a_name_error_from_a_delegated_helper
    settings = Settings.new
    error = assert_raises(NameError) do
      settings.configure { raise NameError, 'missing inside helper' }
    end

    assert_includes error.message, 'missing inside helper'
  end

  def test_legacy_string_filters_match_substrings_without_changing_new_rules
    source = Struct.new(:project_filename).new('lib/generated_client.rb')
    settings = Settings.new
    capture_io do
      settings.add_filter 'generated_'
      settings.add_group 'Generated', 'generated_'
    end
    settings.skip 'generated_'
    settings.group 'New', 'generated_'

    actual = [settings.filters.first, settings.groups.fetch('Generated'),
              settings.filters.last, settings.groups.fetch('New')].map { |filter| filter.matches?(source) }

    assert_equal [true, true, false, false], actual
  end

  def test_string_filter_handles_invalid_path_bytes
    source = Struct.new(:project_filename).new("lib/\xff.rb".b)
    filter = SimpleCov::StringFilter.new('é')

    refute filter.matches?(source)
  end

  def test_formatter_accepts_a_relative_output_directory
    require 'simplecov'
    formatter = SimpleCov::Formatter::Base.new(output_dir: 'coverage/custom')

    assert_equal 'coverage/custom', formatter.send(:displayable_output_path)
  end

  def test_history_rejects_non_object_envelopes
    require 'simplecov'

    Dir.mktmpdir do |dir|
      path = File.join(dir, '.history.json')
      File.write(path, '{"simplecov_history": 42}')

      SimpleCov::History.stub(:history_path, path) do
        assert_equal [], SimpleCov::History.read
      end
    end
  end

  def test_history_with_a_non_object_json_root_is_empty
    require 'simplecov'
    require 'tmpdir'

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, '.history.json'), 'null')

      SimpleCov::History.stub(:history_path, File.join(dir, '.history.json')) do
        assert_equal [], SimpleCov::History.read
      end
    end
  end

  def test_source_file_outside_root_keeps_its_absolute_path
    require 'simplecov'
    root = SimpleCov.root
    SimpleCov.root '/app'

    assert_equal '/appa.rb', SimpleCov::SourceFile.new('/appa.rb', []).project_filename
    assert_equal 'a.rb', SimpleCov::SourceFile.new('/app/a.rb', []).project_filename
  ensure
    SimpleCov.root root
  end

  def test_expected_coverage_does_not_partially_update_on_invalid_input
    settings = Settings.new
    settings.expected_coverage(line: 80)

    assert_raises(SimpleCov::ConfigurationError) { settings.expected_coverage(branch: 70) }
    assert_equal [{ line: 80 }, { line: 80 }], [settings.minimum_coverage, settings.maximum_coverage]
  end

  def test_expected_coverage_limits_are_independent
    settings = Settings.new
    settings.expected_coverage(line: 80)
    settings.minimum_coverage[:line] = 70

    assert_equal 80, settings.maximum_coverage[:line]
  end

  def test_nil_maximum_missed_is_rejected
    assert_raises(SimpleCov::ConfigurationError) { Settings.new.maximum_missed(line: nil) }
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

  def test_a_limit_without_a_meaning_raises
    settings = Settings.new

    wrong = [-> { settings.coverage(:branch) { minimum 5, per: 7 } }, -> { settings.coverage(:line, smallest: 5) },
             -> { settings.minimum_coverage(method: 5) }]

    wrong.each { |setting| assert_raises(SimpleCov::ConfigurationError, &setting) }
    assert_equal [{}, {}], [settings.minimum_coverage, settings.minimum_coverage_by_file]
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

# People edit the baseline file by hand.
class SimpleCovBaselineFileTest < Minitest::Test
  def test_ratchet_reports_regressions_even_if_another_floor_tightens
    baseline = SimpleCov::Baseline.new('a.rb' => {
                                         line: SimpleCov::Baseline::Floor.new(percent: 90, missed: nil),
                                         branch: SimpleCov::Baseline::Floor.new(percent: 50, missed: nil)
                                       })
    outcome = baseline.ratchet('a.rb' => { line: { percent: 80, missed: 2 }, branch: { percent: 70, missed: 1 } })

    assert_equal ['a.rb'], outcome.regressed
    assert_equal 70, outcome.baseline.floor_for('a.rb', :branch).percent
  end

  def test_numeric_zero_test_env_number_is_a_parallel_worker
    require 'simplecov'
    previous = ENV.fetch('TEST_ENV_NUMBER', nil)
    ENV['TEST_ENV_NUMBER'] = '0'

    assert_predicate SimpleCov::ParallelAdapters::GenericAdapter, :active?
  ensure
    ENV['TEST_ENV_NUMBER'] = previous
  end

  def test_non_numeric_test_env_number_is_not_a_parallel_worker
    require 'simplecov'
    previous = ENV.fetch('TEST_ENV_NUMBER', nil)
    ENV['TEST_ENV_NUMBER'] = '_sys'

    refute_predicate SimpleCov::ParallelAdapters::GenericAdapter, :active?
  ensure
    ENV['TEST_ENV_NUMBER'] = previous
  end

  def test_legacy_array_coverage_round_trips
    require 'simplecov'
    root = SimpleCov.root

    Dir.mktmpdir do |dir|
      SimpleCov.root dir
      file = File.join(dir, 'source.rb')
      File.write(file, "x = 1\n")
      result = SimpleCov::Result.from_hash('suite' => { 'coverage' => { file => [1, nil, 0] }, 'timestamp' => 1 }).first

      assert_equal({ 'lines' => [1, nil, 0] }, result.to_hash.fetch('suite').fetch('coverage').fetch(file))
    end
  ensure
    SimpleCov.root root
  end

  def test_ratchet_keeps_unmeasured_files_that_exist
    require 'simplecov'

    Dir.mktmpdir do |dir|
      file = File.join(dir, 'filtered.rb')
      File.write(file, '')
      baseline = SimpleCov::Baseline.new(file => { line: SimpleCov::Baseline::Floor.new(percent: 90, missed: nil) })
      outcome = baseline.ratchet({})

      assert_equal baseline.entries, outcome.baseline.entries
      assert_empty outcome.pruned
    end
  end

  def test_ratchet_prunes_only_missing_files
    require 'simplecov'

    Dir.mktmpdir do |dir|
      file = File.join(dir, 'gone.rb')
      baseline = SimpleCov::Baseline.new(file => { line: SimpleCov::Baseline::Floor.new(percent: 90, missed: nil) })
      outcome = baseline.ratchet({})

      assert_equal [file], outcome.pruned
      assert_empty outcome.baseline.entries
    end
  end

  def test_ratchet_does_not_add_a_missed_allowance_to_a_percent_only_floor
    baseline = SimpleCov::Baseline.new('a.rb' => { line: SimpleCov::Baseline::Floor.new(percent: 90, missed: nil) })
    outcome = baseline.ratchet('a.rb' => { line: { percent: 80, missed: 2 } })

    assert_nil outcome.baseline.floor_for('a.rb', :line).missed
    assert_equal ['a.rb'], outcome.regressed
  end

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
