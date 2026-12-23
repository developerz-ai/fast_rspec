# frozen_string_literal: true

require_relative 'support/runs'

class MinitestCompatTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  # Every file of minitest 5.27, minitest-mock, minitest-parallel_fork and minitest 6 that an app or a gem can require
  # (error_on_warning last: it turns the others' warnings into errors).
  # `complete` prints and `sprint` reads the command line, so those two are only looked up.
  PATHS = %w[
    minitest minitest/assertions minitest/autorun minitest/benchmark minitest/bisect minitest/compress
    minitest/expectations minitest/find_minimal_combination minitest/hell
    minitest/manual_plugins minitest/mock minitest/parallel minitest/path_expander minitest/pride
    minitest/pride_plugin minitest/server minitest/server_plugin minitest/spec minitest/sprint_plugin
    minitest/test minitest/test_task minitest/unit
    minitest/parallel_fork minitest/parallel_fork/fail_fast minitest/parallel_fork/halt
    minitest/parallel_fork/interrupt minitest/error_on_warning
  ].freeze
  COMMANDS = %w[minitest/complete minitest/sprint].freeze

  def test_every_path_is_ours_and_no_upstream_file_loads
    code = <<~RUBY
      #{PATHS.inspect}.each { |path| require path }
      puts #{(PATHS + COMMANDS).inspect}.map { |path| $LOAD_PATH.map { |dir| File.join(dir, path + '.rb') }.find { |file| File.file?(file) } }
      puts $LOADED_FEATURES.grep(%r{gems/minitest-(\\d|mock|parallel_fork)|oracles/minitest/lib})
      $stdout.flush
      exit!(true)
    RUBY
    out = ruby("$stdout.sync = true\n#{code}")
    ours = (PATHS + COMMANDS).map { |path| "#{MinitestRuns::LIB}/compat/#{path}.rb" }

    assert_equal ours, out.lines(chomp: true).grep(%r{\A/})
  end

  PATHS.each do |path|
    define_method(:"test_#{path}_can_be_required_first") { ruby("require #{path.inspect}; exit!(true)") }
  end

  def test_version_follows_the_bundle
    code = "require 'minitest'; puts Minitest::VERSION"

    assert_equal "6.1.0\n", ruby(code)
    assert_equal "5.27.0\n", ruby("#{MinitestRuns::LEGACY}; #{code}")
  end

  # Upstream's 6 leaves it to the minitest-mock gem.
  def test_autorun_brings_the_mock_with_either_major
    code = "require 'minitest/autorun'; puts [Minitest::VERSION, 'a'.dup.stub(:size, 7, &:size), " \
           "defined?(Minitest::Mock)].join(' '); exit!(true)"

    assert_equal "6.1.0 7 constant\n", ruby("$stdout.sync = true; #{code}")
    assert_equal "5.27.0 7 constant\n", ruby("$stdout.sync = true; #{MinitestRuns::LEGACY}; #{code}")
  end

  # ActiveSupport asks before it loads the plugin of railties, which may not be installed.
  def test_plugins_are_loaded_by_name_in_minitest_6_only
    code = "require 'minitest'; puts Minitest.respond_to?(:load)"

    assert_equal "true\n", ruby(code)
    assert_equal "false\n", ruby("#{MinitestRuns::LEGACY}; #{code}")
    assert_equal "true\n", ruby("#{MinitestRuns::LEGACY}; require 'minitest/manual_plugins'; #{code}")
  end

  private

  def ruby(code)
    out, status = Open3.capture2(MinitestRuns::UNBUNDLED, RbConfig.ruby, *MinitestRuns::LOAD_PATH_FLAGS, '-e', code,
                                 err: File::NULL)

    assert_predicate status, :success?, "#{code}\n#{out}"

    out
  end
end
