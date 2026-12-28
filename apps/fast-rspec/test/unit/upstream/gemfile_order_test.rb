# frozen_string_literal: true

require 'test_helper'
require_relative 'support/bundles'

# Bundler.require loads the gems in the order of the Gemfile, those that need an upstream library above ours too.
class UpstreamGemfileOrderTest < Minitest::Test
  parallelize_me!
  include UpstreamBundles

  # With a part of each library that is loaded by itself, and gems that need them: `users_first` some, `users_rest` all.
  LIBRARIES = {
    'rspec-core' => { 'rspec/core' => UPSTREAMS_RSPEC, 'rspec/autorun' => 'RSpec::Core::Runner.autorun' },
    'rspec-mocks' => { 'rspec/mocks' => '' }, 'webmock' => { 'webmock' => '', 'webmock/rspec' => '' },
    'minitest' => { 'minitest' => <<~RUBY, 'minitest/mock' => '', 'minitest/autorun' => 'Minitest.autorun' }
      module Minitest
        VERSION = '6.0.0'
        class Runnable; end
        class << self; attr_accessor :seed; def autorun = @@installed_at_exit = true; end
      end
    RUBY
  }.freeze

  # In a server, a console or a rake task, which no suite is run by.
  def test_the_order_of_the_gemfile_does_not_matter_and_no_library_is_half_ours
    loaded = "Bundler.require; puts $LOADED_FEATURES.grep(%r{/vendor/(?:#{LIBRARIES.keys.join('|')})/}).size"
    { %w[users_first fast_rspec users_rest] => 6, %w[fast_rspec users_first users_rest] => 0 }.each do |order, files|
      with_libraries(order) { |run| assert_equal "#{files}\n", run.call('-e', loaded), order.join(', ') }
    end
  end

  def test_a_suite_that_starts_after_such_a_gem_has_loaded_upstreams_framework_starts_over_on_ours
    suites = {
      'a_spec.rb' => "require 'rspec/autorun'; RSpec.describe('a') { it('runs') {} }",
      'a_test.rb' => "require 'minitest/autorun'; class ATest < Minitest::Test; def test_it = pass; end"
    }.transform_values { |suite| "Bundler.require; #{suite}" }
    with_libraries(%w[users_first fast_rspec users_rest], suites) do |run|
      assert_includes run.call('a_spec.rb'), "\n1 example, 0 failures\n"
      assert_includes run.call('a_test.rb'), "\n1 runs, 1 assertions, 0 failures, 0 errors, 0 skips\n"
    end
  end

  def test_a_script_that_calls_upstreams_runner_itself_is_refused
    with_libraries(%w[users_first fast_rspec users_rest]) do |run|
      out = run.call('-e', "Bundler.require; RSpec::Core::Runner.run(['spec']); puts 'ran'")

      assert_match(/upstream rspec-core is running this suite.* the first line of .*spec_helper\.rb/, out)
      refute_match(/^ran/, out)
    end
  end

  def test_a_task_that_runs_specs_on_upstreams_framework_ends_with_the_remedy
    with_libraries(%w[users_first fast_rspec users_rest]) do |run|
      out = run.call('-e', "Bundler.require; RSpec.world.example_groups << 1; puts 'ran'")

      assert_match(/\Aran\nfast_rspec: upstream rspec-core is.* the first line of .*spec_helper\.rb\. .*\n\z/, out)
    end
  end

  private

  def with_libraries(order, more = {}, &)
    files = LIBRARIES.flat_map do |gem, features|
      [["vendor/#{gem}/#{gem}.gemspec", gemspec(gem)],
       *features.map { |feature, code| ["vendor/#{gem}/lib/#{feature}.rb", code] }]
    end
    features = LIBRARIES.values.flat_map(&:keys).grep_v(/autorun/)
    { 'users_first' => %w[rspec/core minitest webmock], 'users_rest' => features }.each do |gem, needed|
      files << ["vendor/#{gem}/#{gem}.gemspec", gemspec(gem, needs: LIBRARIES.keys)]
      files << ["vendor/#{gem}/lib/#{gem}.rb", needed.map { |feature| "require '#{feature}'\n" }.join]
    end
    lines = order.map { |gem| "gem '#{gem}', path: '#{gem == 'fast_rspec' ? ROOT : 'vendor'}'\n" }
    with_bundle('', { **files.to_h, 'Gemfile' => lines.join, **more }, &)
  end
end
