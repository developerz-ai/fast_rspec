# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/doctor'
require_relative 'support/repair'

# What `fast_rspec doctor --fix` does to helpers and scripts, and what it leaves to be done.
class DoctorFixTest < Minitest::Test
  include DoctorRepair

  SIMPLECOV = { 'Gemfile' => "#{HEAD}group :test do\n  gem 'simplecov'%s\nend\n", '.simplecov' => "SimpleCov.start\n",
                'spec/spec_helper.rb' => "require 'a'\n" }.freeze

  def test_a_binstub_starts_ours_and_keeps_what_the_project_added
    stub = "#!/usr/bin/env ruby\nENV['A'] = '1'\nload Gem.bin_path('rspec-core', 'rspec')\n"
    _, report, files = fix({ 'Gemfile' => RAILS, 'bin/rspec' => stub })

    assert_equal stub.sub('rspec-core', 'fast_rspec'), files['bin/rspec']
    assert_includes report, 'bin/rspec: starts fast_rspec in place of rspec-core'
  end

  # Which command `bundle exec rspec` finds is a matter of what was installed last.
  def test_a_helper_loads_ours_where_upstreams_command_may_start_the_suite
    files = { 'Gemfile' => "#{HEAD}group :test do\n  gem 'rspec'\n  gem 'rspec-its'\nend\n", 'spec/a_spec.rb' => '',
              'spec/spec_helper.rb' => "# frozen_string_literal: true\n\n# Setup\nRSpec.configure { }\n" }
    after = fix(files, needs: { 'rspec' => %w[rspec-core], 'rspec-its' => %w[rspec-core] }).last

    assert_equal "# frozen_string_literal: true\n\nrequire 'fast_rspec'\n\n# Setup\nRSpec.configure { }\n",
                 after['spec/spec_helper.rb']
  end

  # Such a project runs on both stacks.
  def test_a_helper_that_loads_ours_under_a_condition_is_left_alone
    helper = "begin\n  require 'fast_rspec'\nrescue LoadError\nend\n"
    files = { 'Gemfile' => "#{HEAD}gem 'webmock'\n", 'spec/spec_helper.rb' => helper, 'spec/a_spec.rb' => "WebMock\n" }
    _, report, after = fix(files)

    assert_equal helper, after['spec/spec_helper.rb']
    assert_includes report, 'spec/spec_helper.rb: it loads fast_rspec under a condition'
  end

  # `Bundler.require` without groups does not load ours, so something else has to.
  def test_what_only_bundler_loaded_is_loaded_by_a_helper_from_now_on
    files = { 'Gemfile' => "#{HEAD}gem 'webmock'\n", 'spec/a_spec.rb' => "WebMock.enable!\n" }
    after = fix({ **files, 'spec/spec_helper.rb' => "Bundler.require\n" }).last

    assert_includes fix(files)[1], 'webmock stays in the bundle: only Bundler.require loads it, and there is no helper'
    assert_equal [HEAD + OUR_GROUP, "require 'fast_rspec'\n\nBundler.require\n"],
                 after.values_at('Gemfile', 'spec/spec_helper.rb')
  end

  def test_what_only_the_old_stack_brought_is_named_where_that_was
    files = { 'Gemfile' => RAILS, 'app/diff.rb' => "require 'diff/lcs'\n", 'spec/a_spec.rb' => "Hashdiff.diff(1, 2)\n",
              'lib/b.rb' => "REXML::Document\n" }
    status, report, after = fix(files, needs: { 'rspec-rails' => %w[diff-lcs], 'webmock' => %w[hashdiff rexml] })

    assert_equal [1, %w[fast_rspec diff-lcs hashdiff]], [status, after['Gemfile'].scan(/^  gem '([^']+)'/).flatten]
    assert_equal ["require 'hashdiff'\n\nHashdiff.diff(1, 2)\n", files['lib/b.rb']],
                 after.values_at('spec/a_spec.rb', 'lib/b.rb')
    assert_match(%r{To do:\n  - add `gem 'rexml'` to the Gemfile and `require 'rexml/document'` to lib/b\.rb:}, report)
  end

  def test_coverage_that_bundler_had_started_starts_again
    after = ['', ', require: false'].map { |option| fix(simplecov(option)).last['spec/spec_helper.rb'] }

    assert_equal ["require 'simplecov'\nrequire 'a'\n", "require 'a'\n"], after
  end

  # Once its line is gone nothing tells that it said `require: false`, and that coverage had never started.
  def test_a_second_run_does_not_start_coverage_that_the_first_left_alone
    first = fix(simplecov(', require: false')).last

    refute_includes first['Gemfile'], 'simplecov'
    assert_equal first, fix(first).last
  end

  # The line that goes is what tells that the project came from 0.x.
  def test_what_only_the_old_gemfile_shows_is_still_to_be_done
    files = { **simplecov(''), 'spec/spec_helper.rb' => "require 'simplecov'\nSimpleCov.minimum_coverage 90\n" }
    status, report, = fix(files, versions: { 'simplecov' => Gem::Version.new('0.22.0') })

    assert_equal 1, status
    assert_includes report, 'took out simplecov'
    assert_match(/check `minimum_coverage` in \S+ against the first report\. The next run cannot tell/, report)
  end

  # Bundler overwrites the commands of the other projects without a word.
  def test_the_commands_in_a_shared_directory_are_mentioned_before_they_change
    added = fix({ 'Gemfile' => RAILS }, shared: true)[1]
    there = fix({ 'Gemfile' => "#{HEAD}gem 'fast_rspec'\ngem 'vcr'\n" }, shared: true)[1]

    assert_match(%r{share a gem directory, .*`bundle config set --local path vendor/bundle`\.\n\z}, added)
    assert_match(/and then the tests\.\n\z/, there)
    assert_match(/and then the tests\.\n\z/, fix({ 'Gemfile' => RAILS })[1])
  end

  # As `bundle exec` in a directory below that of the Gemfile, or with BUNDLE_GEMFILE. This process has one of those.
  def test_the_command_leaves_a_gemfile_alone_that_is_not_in_this_directory
    out = StringIO.new
    status = Dir.mktmpdir { |dir| Dir.chdir(dir) { FastRspec::CLI.new(%w[doctor --fix], out: out).run } }

    assert_equal 1, status
    assert_match(%r{\ANothing changed: this directory goes by /.*Gemfile\.\n\z}, out.string)
  end

  private

  def simplecov(option) = { **SIMPLECOV, 'Gemfile' => format(SIMPLECOV['Gemfile'], option) }
end
