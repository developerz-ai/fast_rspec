# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# What a project gets without Bundler from a gem directory that others share, where fast_rspec is installed.
class UnaskedTest < Minitest::Test
  parallelize_me!

  ROOT = File.expand_path('../../..', __dir__)
  UPSTREAM = {
    'faker' => %w[faker], 'minitest' => %w[minitest minitest/autorun minitest/test_task],
    'minitest-server' => %w[minitest/server_plugin], 'rspec' => %w[rspec],
    'rspec-core' => %w[rspec/core rspec/core/rake_task], 'rspec-expectations' => %w[rspec/expectations rspec/matchers],
    'rspec-mocks' => %w[rspec/mocks], 'rspec-rails' => %w[rspec/rails rspec-rails],
    'rspec-support' => %w[rspec/support], 'simplecov' => %w[simplecov], 'vcr' => %w[vcr],
    'webmock' => %w[webmock webmock/rspec]
  }.freeze
  # Below the first level of lib/compat, those with which a process begins: what upstream's READMEs and generators,
  # Rails, Rake tasks and the helpers of public projects require before anything else of that library.
  BEGINNINGS = %w[
    database_cleaner/active_record database_cleaner/core database_cleaner/cucumber database_cleaner/mongo
    database_cleaner/mongoid database_cleaner/redis database_cleaner/sequel minitest/assertions minitest/autorun
    minitest/benchmark minitest/hell minitest/mock minitest/pride minitest/spec minitest/test minitest/test_task
    minitest/unit rspec/autorun rspec/core rspec/core/rake_task rspec/expectations
    rspec/expectations/minitest_integration rspec/matchers rspec/matchers/fail_matchers rspec/mocks
    rspec/mocks/minitest_integration rspec/mocks/standalone rspec/rails rspec/support simplecov/autostart
    simplecov/no_defaults webmock/cucumber webmock/minitest webmock/rspec
    webmock/rspec/matchers webmock/test_unit
  ].freeze
  LEFT_BEHIND = <<~RUBY
    puts [$LOAD_PATH.grep(/fast_rspec/), Gem.loaded_specs.key?('fast_rspec'), Gem.activated_gem_paths].inspect
  RUBY

  def test_each_library_is_upstreams_where_its_gem_is_installed
    features = %w[faker minitest/test_task minitest/autorun rspec/core/rake_task rspec rspec/matchers rspec/mocks
                  rspec/support rspec/rails simplecov vcr webmock/rspec]
    with_gems(*UPSTREAM.keys) do |run|
      out = run.call('-e', "#{features}.each { |feature| require feature }\n#{LEFT_BEHIND}")

      # The directories of 11 gems. RubyGems tells those of `ruby -I` by their number.
      assert_equal [*features.map { |feature| "upstream's #{feature}" }, '[[], false, 11]'], out.lines(chomp: true)
      %w[gem_that_does_not_exist minitest/mock].each do |missing|
        out = run.call('-e', "require 'minitest'\nbegin; require '#{missing}'; rescue LoadError => e; p e.path; end")

        assert_equal "upstream's minitest\n#{missing.inspect}\n", out
      end
    end
  end

  def test_every_file_with_which_a_process_begins_asks_first
    first = Dir.children("#{ROOT}/lib/compat").filter_map { |name| name.delete_suffix!('.rb') } + BEGINNINGS
    silent = first.reject do |feature|
      File.read("#{ROOT}/lib/compat/#{feature}.rb").include?(<<~RUBY)
        # frozen_string_literal: true

        unless defined?(Bundler)
          require_relative '#{'../' * feature.count('/')}../fast_rspec/upstream/unasked'
          return if FastRspec::Upstream.goes_first?(__FILE__)
        end
      RUBY
    end

    assert_empty silent
  end

  def test_no_library_is_half_ours
    with_gems('rspec-mocks', 'vcr') do |run|
      out = run.call('-e', '%w[rspec/core rspec/mocks vcr].each { |feature| require feature }; puts RSpec::Mocks.name')

      assert_equal "upstream's vcr\nRSpec::Mocks\n", out
    end
  end

  # The inner files do not ask. Where one is the very first, the process gets ours, and nothing but ours.
  def test_a_process_that_begins_with_an_inner_file_is_ours_as_a_whole
    with_gems('minitest', 'rspec-core', 'rspec-mocks', 'rspec-support', 'webmock') do |run|
      %w[rspec/core/version webmock/util/headers].each do |inner|
        out = run.call('-e', <<~RUBY)
          %w[#{inner} webmock rspec/core rspec/mocks minitest].each { |feature| require feature }
          p [RSpec::Mocks, Minitest, WebMock].map { |library| Object.const_source_location(library.name).first[/fast_rspec/] }
        RUBY

        assert_equal %(["fast_rspec", "fast_rspec", "fast_rspec"]\n), out, inner
      end
    end
  end

  # A spec helper may load what is there, `begin; require 'vcr'; rescue LoadError`, and stays with upstream's RSpec.
  def test_what_is_not_installed_comes_from_us_and_brings_nothing_else_along
    with_gems('minitest', 'rspec-core', 'rspec-mocks', 'faker') do |run|
      out = run.call('-e', <<~RUBY)
        module RSpec
          def self.world = Struct.new(:example_groups).new([])
          module Core; class Runner; def run = nil; def self.installed_at_exit? = true; end; end
        end
        2.times { require 'vcr' }
        p VCR.version.class
        %w[rspec/core rspec/mocks faker minitest].each { |feature| require feature }
        p Gem.loaded_specs.key?('fast_rspec')
      RUBY

      assert_equal <<~TEXT, out
        String
        upstream's rspec/core
        upstream's rspec/mocks
        upstream's faker
        upstream's minitest
        false
      TEXT
    end
  end

  def test_whoever_installed_only_ours_can_use_it_without_asking
    with_gems do |run|
      out = run.call('-e', "require 'rspec/autorun'; RSpec.describe('a') { it('b') { expect([1]).to include(1) } }")

      assert_includes out, "\n1 example, 0 failures\n"
      out = run.call('-e', "require 'minitest/autorun'; Class.new(Minitest::Test) { def test_a = assert(true) }")

      assert_includes out, "\n1 runs, 1 assertions, 0 failures, 0 errors, 0 skips\n"
    end
  end

  def test_whoever_asks_for_ours_gets_it_with_upstreams_installed
    ours = "%w[minitest rspec/core faker].each { |feature| require feature }; p Minitest.respond_to?(:legacy_api?)\n"
    with_gems('minitest', 'rspec-core', 'faker') do |run|
      { ['-rfast_rspec'] => '', [] => "gem 'fast_rspec'", ['-w'] => "require 'fast_rspec'",
        ['-rvcr'] => "require 'fast_rspec'" }.each do |options, first|
        assert_equal "true\n", run.call(*options, '-e', "#{first}\n#{ours}"), [options, first].inspect
      end
      command = "ARGV.replace(['--version']); load Gem.activate_bin_path('fast_rspec', 'rspec', '>= 0')"

      assert_match(/\ARSpec \d/, run.call('-e', command))
    end
  end

  # Another RubyGems may not have all that this needs. Then a process gets ours, whole, as it did before.
  def test_with_a_rubygems_that_differs_nothing_is_touched
    changes = ['Gem::Specification.undef_method(:activated=)',
               'Gem::Specification.singleton_class.undef_method(:stubs_for)',
               'def Gem.add_to_load_path(*paths) = $LOAD_PATH.insert(Gem.load_path_insert_index, *paths)']
    with_gems('minitest') do |run|
      changes.each do |change|
        out = run.call('-e', <<~RUBY)
          #{change}
          require 'minitest'
          p Gem.loaded_specs.key?('fast_rspec'), $LOAD_PATH.grep(/fast_rspec/).any?, Minitest.respond_to?(:legacy_api?)
        RUBY

        assert_equal "true\ntrue\ntrue\n", out, change
      end
    end
  end

  # In a bundle nothing of this may happen, also not while an error over the very file is being rescued, by which it is
  # known that RubyGems has picked us. A Bundler that has set nothing up yet may be about to.
  def test_in_a_bundle_nothing_gives_way
    with_gems('minitest', 'simplecov', 'vcr') do |run, home|
      gems = %w[fast_rspec minitest simplecov vcr].map { |name| "gem '#{name}'" }
      File.write("#{home}/Gemfile", ["source 'https://rubygems.org'", *gems].join("\n"))
      out = run.call('-rbundler/setup', '-e', <<~'RUBY')
        require 'fast_rspec/base'
        def upstream?(library) = !Object.const_source_location(library.name).first.include?('/fast_rspec/')
        before = $LOAD_PATH.dup
        state = -> { [$LOAD_PATH == before, Gem.loaded_specs.key?('fast_rspec')] }
        begin; require 'x'; rescue LoadError; require 'minitest'; end
        failed = Class.new(LoadError) { def path = 'vcr' }
        begin; raise failed; rescue LoadError; require 'vcr'; end
        p state.call, [Minitest, VCR].map { |library| upstream?(library) }, FastRspec::Upstream.respond_to?(:goes_first?)

        require 'fast_rspec/upstream/unasked'
        begin; raise failed; rescue LoadError; p FastRspec::Upstream.goes_first?("#{FastRspec::COMPAT}/vcr.rb"); end
        p state.call
      RUBY

      assert_equal "[true, true]\n[false, false]\nfalse\nfalse\n[true, true]\n", out
      assert_equal "true\n", run.call('-rbundler', '-e', "require 'minitest'; p Minitest.respond_to?(:legacy_api?)")
    end
  end

  # Of all files with one name, Minitest 5 loads the first, and `minitest_bisect` needs that of minitest-server.
  def test_plugins_of_other_gems_are_not_hidden_by_ours
    with_gems('minitest-server') do |run|
      out = run.call('-e', <<~RUBY)
        module Minitest; class Runnable; end; end
        Gem.find_files('minitest/*_plugin.rb').uniq { |path| File.basename(path) }.each { |path| require path }
        p defined?(FastRspec::Upstream)
      RUBY

      assert_equal "upstream's minitest/server_plugin\nnil\n", out
    end
  end

  private

  # A gem directory with ours and `names` in it.
  def with_gems(*names)
    Dir.mktmpdir do |home|
      FileUtils.mkdir_p(%W[#{home}/specifications #{home}/gems])
      File.write("#{home}/truffleruby_gem_dir_marker.txt", '') # or TruffleRuby warns of another Ruby's gems
      ours = Gem::Specification.load("#{ROOT}/fast_rspec.gemspec")
      File.write("#{home}/specifications/#{ours.full_name}.gemspec", ours.to_ruby)
      File.symlink(ROOT, "#{home}/gems/#{ours.full_name}")
      names.each { |name| install(home, name) }
      env = Bundler.unbundled_env.merge('GEM_HOME' => home, 'GEM_PATH' => home)
      run = ->(*command) { Open3.capture2e(env, RbConfig.ruby, *command, unsetenv_others: true, chdir: home).first }
      yield run, home
    end
  end

  def install(home, name)
    spec = Gem::Specification.new(name, '5.0.0') { |gem| gem.summary = gem.author = 'test' }
    File.write("#{home}/specifications/#{spec.full_name}.gemspec", spec.to_ruby)
    UPSTREAM.fetch(name).each do |feature|
      path = "#{home}/gems/#{spec.full_name}/lib/#{feature}.rb"
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, %(puts "upstream's #{feature}"))
    end
  end
end
