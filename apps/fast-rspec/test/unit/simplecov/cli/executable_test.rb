# frozen_string_literal: true

require 'test_helper'
require_relative '../support/executable'
require_relative '../../upstream/support/bundles'

# The command as projects start it.
class SimpleCovExecutableTest < Minitest::Test
  parallelize_me!
  include CoverageExecutable
  include UpstreamBundles

  def test_the_gem_has_a_command_for_each_of_its_programs
    executables = Dir.chdir(UpstreamBundles::ROOT) { Gem::Specification.load('fast_rspec.gemspec').executables }

    assert_equal Dir.children("#{UpstreamBundles::ROOT}/exe").sort, executables.sort
  end

  # Neither the runner nor a frontend, and of the library only what the question needs.
  def test_it_loads_little
    in_directory('list.rb' => 'at_exit { puts $LOADED_FEATURES.grep(%r{/lib/(?:fast_rspec|compat)/}) }',
                 'coverage/coverage.json' => '{"coverage":{}}') do |dir|
      out, _, status = RubyCommand.capture(ENVIRONMENT, '-r./list', EXECUTABLE, 'uncovered', chdir: dir)
      answer, *files = out.lines(chomp: true)
      files.map! { |path| path[%r{/lib/(.*)}, 1] }

      assert_equal ['simplecov uncovered: nothing to report', true], [answer, status.success?]
      assert_operator files.size, :<=, 15, files.join("\n")
      assert_empty files.grep_v(%r{\Afast_rspec/batteries/simplecov/})
    end
  end

  # simplecov-lcov, say, brings simplecov along, whose files Bundler may put ahead of ours.
  def test_it_is_ours_beside_upstreams_gem
    settings = "require 'simplecov'\nSimpleCov.coverage_dir 'reports'\nabort 'upstream' if defined?(SimpleCov::UPSTREAM)"

    with_bundle("gem 'simplecov', path: 'vendor'", '.simplecov' => settings) do |run|
      assert_equal "simplecov uncovered: reports/coverage.json not found\n", run.call(EXECUTABLE, 'uncovered')
    end
  end
end
