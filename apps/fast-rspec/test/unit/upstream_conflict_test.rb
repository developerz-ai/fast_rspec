# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# What happens where an upstream gem is still in the bundle.
class UpstreamConflictTest < Minitest::Test
  parallelize_me!

  ROOT = File.expand_path('../..', __dir__)
  PATHS = ["-I#{ROOT}/lib/compat", "-I#{ROOT}/lib"].freeze
  RUNNING_MINITEST = <<~RUBY
    module Minitest
      VERSION = '5.27.0'
      @@installed_at_exit = true
      class Runnable; end
      class << self; attr_accessor :seed; end
    end
  RUBY

  # A gem such as rspec-its brings rspec-core along, which Bundler may put ahead of us.
  def test_the_rspec_command_is_ours_whatever_comes_first_on_the_load_path
    with_upstream('rspec/core.rb' => "abort 'upstream'") do |dir|
      out, status = Open3.capture2e(RbConfig.ruby, *PATHS, "-I#{dir}", "#{ROOT}/exe/rspec", '--version')

      assert_predicate status, :success?, out
    end
  end

  # `bundle exec rspec` may find the command of an rspec-core that another gem brought along.
  def test_upstreams_rspec_command_hands_over_to_ours_with_its_arguments
    command = <<~RUBY
      module RSpec
        def self.world = Struct.new(:example_groups).new([])
        module Core; class Runner; def run = nil; end; end
      end
      Gem.loaded_specs['fast_rspec'] = Gem::Specification.new('fast_rspec') unless ARGV.include?('without_gem')
      ARGV.grep(/_spec/).each { |file| load file }
    RUBY
    with_upstream('rspec' => command) do |dir|
      %w[fast_rspec webmock].each do |feature|
        File.write("#{dir}/a_spec.rb", "require '#{feature}'\nRSpec.describe('handed over') { it('runs') {} }")
        out, status = Open3.capture2e(RbConfig.ruby, *PATHS, "#{dir}/rspec", '-fd', "#{dir}/a_spec.rb")

        assert_predicate status, :success?, out
        assert_match(/^handed over\n  runs$.*^1 example, 0 failures$/m, out)
      end

      # The oracles run our batteries under upstream's RSpec, with nothing but the load path.
      File.write("#{dir}/a_spec.rb", "require 'webmock'\nputs 'still upstream'")
      out, = Open3.capture2e(RbConfig.ruby, *PATHS, "#{dir}/rspec", "#{dir}/a_spec.rb", 'without_gem')

      assert_equal "still upstream\n", out
    end
  end

  def test_a_run_under_upstreams_rspec_is_refused_with_a_reason
    upstream = 'module RSpec; module Core; class Runner; def run = nil; end; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      out, status = Open3.capture2e(RbConfig.ruby, *PATHS, "-I#{dir}", '-rupstream', '-e', "require 'fast_rspec'")

      refute_predicate status, :success?
      assert_includes out, "make `require 'fast_rspec'` the first line of spec/spec_helper.rb"
    end
  end

  STARTS_LATE = { 'a_test.rb' => <<~'RUBY', 'support/late.rb' => '', 'loader.rb' => <<~'LOADER' }.freeze
    require 'minitest/autorun'
    require 'fast_rspec'
    require 'minitest/autorun'
    require 'late'
    Minitest.singleton_class.prepend(Module.new { def run(args) = puts("#{$PROGRAM_NAME} #{args}") || super })
    class LateTest < Minitest::Test
      def test_it = assert_equal('5.27.0', Minitest::VERSION)
    end
  RUBY
    $LOAD_PATH.unshift('./support')
    file, *rest = ARGV
    ARGV.clear
    Process.setproctitle([$PROGRAM_NAME, file, *rest].join(' ')) if rest.delete('--title')
    require "./#{file}"
    ARGV.replace(rest)
  LOADER

  # Also where a program of its own, such as rake's loader or `m`, loaded the test file.
  def test_a_command_that_loaded_upstreams_minitest_first_starts_over_on_ours_as_it_was
    with_bundle("gem 'minitest', '~> 5.0', path: 'vendor'", STARTS_LATE) do |run|
      options = ['-v', '-n', '/a b|it/']
      { ['-e', "require 'minitest/autorun'; require './a_test.rb'", '--', *options] => ['-e', options],
        ['-w', 'a_test.rb', *options] => ['a_test.rb', options],
        ['loader.rb', 'a_test.rb', *options] => ['loader.rb', options],
        ['loader.rb', 'a_test.rb', '--title'] => ['loader.rb', []],
        ['loader.rb', 'a_test.rb', '--title', '-v', '--seed',
         '4'] => ['loader.rb', ['-v', '--seed', '4']] }.each do |command, (program, arguments)|
        out = run.call(*(%w[-Isupport] unless program == 'loader.rb'), *command)

        assert_equal "#{program} #{arguments}\n", out.lines.first
        assert_includes out, "\n1 runs, 1 assertions, 0 failures, 0 errors, 0 skips\n"
      end
    end
  end

  # In a title `/a b|it/` is two words, and `-n /a` other tests. Even if there are files of these names.
  def test_a_title_whose_arguments_cannot_be_told_apart_is_not_started_over
    skip 'JRuby does not set a title: the system still knows the arguments' if RUBY_ENGINE == 'jruby'

    with_bundle("gem 'minitest', '~> 5.0', path: 'vendor'", 'one' => '', 'two' => '', **STARTS_LATE) do |run|
      ['/a b|it/', 'one two'].each do |name|
        out = run.call('loader.rb', 'a_test.rb', '--title', '-n', name)

        assert_includes out, 'start the suite with `bundle exec fast_rspec`, or make'
        refute_includes out, ' runs, '
      end
    end
  end

  # What macOS has instead of /proc is `ps`, which shows no quotes, and Windows has nothing.
  WITHOUT_PROC = {
    'no_proc.rb' => <<~'RUBY', 'no_ps.rb' => <<~RUBY
      File.singleton_class.prepend(Module.new do
        def binread(path, *) = path.to_s.match?(%r{\A/proc/\d+/cmdline}) ? raise(Errno::ENOENT, path) : super
      end)
    RUBY
      IO.singleton_class.prepend(Module.new { def popen(*) = raise(Errno::ENOENT, 'ps') })
    RUBY
  }.freeze

  # The options of `ruby -I support -S rspec`, which upstream's Rake task takes, too.
  def test_the_handed_over_rspec_command_keeps_the_options_for_ruby
    upstream = <<~RUBY
      module RSpec
        def self.world = Struct.new(:example_groups).new([])
        module Core; class Runner; def run = nil; end; end
      end
      load 'a_spec.rb'
    RUBY
    spec = "require 'fast_rspec'\nrequire 'late'\nRSpec.describe('a') { it('runs') { puts \"-w \#{$VERBOSE}\" } }"
    files = { 'rspec' => upstream, 'a_spec.rb' => spec, 'support/a_spec.rb' => spec, 'support/rspec/late.rb' => '' }
    with_bundle('', **files, **WITHOUT_PROC) do |run|
      # `support/rspec` is not the program, for all its name.
      { %w[-w -Isupport/rspec] => true, %w[-w -I support/rspec] => true, %w[-r./no_proc -w -I support/rspec] => true,
        %w[-r./no_proc -r./no_ps -w -I support/rspec] => false }.each do |options, all|
        out = run.call(*options, 'rspec', 'a_spec.rb')

        assert_includes out, "\n1 example, 0 failures\n"
        assert_includes out, "-w #{all}\n"
      end
      [%w[-C support], %w[-Csupport]].each do |directory|
        assert_includes run.call('-w', *directory, '-I', 'rspec', '../rspec', 'a_spec.rb'), "-w true\n"
      end
    end
  end

  # What came from a pipe is gone, and a fork would start over what its parent does.
  def test_where_nothing_can_start_over_the_message_names_a_way_that_works
    late = "require 'minitest/autorun'; require 'fast_rspec'"
    forked = "fork { #{late} }; Process.wait"
    ways = { ['-e', "$PROGRAM_NAME = 'title'; #{late}"] => 'the first line of the file that loads Minitest' }
    ways[['-e', forked]] = "add `t.test_prelude = 'require \"fast_rspec\"'`" if Process.respond_to?(:fork)
    with_bundle do |run|
      ways.each do |command, way|
        out = run.call(*command)

        assert_includes out, 'start the suite with `bundle exec fast_rspec`, or '
        assert_includes out, way
      end
    end
  end

  # Upstream's test class would get half of our methods.
  def test_our_minitest_is_not_loaded_on_top_of_upstreams
    out = with_bundle do |run|
      run.call('-e', "require 'minitest'; Minitest.seed = 1; require 'fast_rspec'; require 'minitest/autorun'")
    end

    assert_includes out, 'upstream minitest is running this suite, not fast_rspec'
  end

  # Bundler puts minitest ahead of us where only a gem that sorts after us needs it.
  def test_the_doctor_knows_the_order_bundler_gives_the_load_path
    out = in_bundle(<<~RUBY)
      before = $LOAD_PATH.dup
      served = $LOAD_PATH.resolve_feature_path('minitest').last
      require 'fast_rspec/base'
      bundle = FastRspec::Doctor::Bundle.current
      derived = bundle.load_path.filter_map { |gem, path| path unless gem == 'bundler' } # there from the start
      p served.include?('/vendor/minitest/'), bundle.ahead, before & derived == derived
    RUBY

    assert_equal "true\n[\"minitest\", \"simplecov\"]\ntrue\n", out
  end

  # A suite written for Minitest 5 loses `stub` and more when that line goes.
  def test_a_line_for_minitest_5_decides_how_ours_behaves_with_and_without_a_lockfile
    script = <<~RUBY
      require 'fast_rspec'
      require 'minitest'
      bundle = FastRspec::Doctor::Bundle.current
      p [bundle.deciding, bundle.unrequired, Minitest::VERSION, Minitest.respond_to?(:legacy_api?)]
    RUBY
    { "gem 'minitest', '~> 5.0', path: 'vendor'" => [], "gem 'minitest', '< 6', path: 'vendor', require: false" =>
      %w[minitest] }.each do |line, unrequired|
      with_bundle(line) do |run|
        2.times { assert_equal "#{[%w[minitest], unrequired, '5.27.0', true]}\n", run.call('-e', script), line }
      end
    end
  end

  def test_a_run_on_upstreams_minitest_ends_with_the_remedy
    plugins = "Gem.find_files('minitest/*_plugin.rb').each { |file| require file }"
    ["require 'minitest/autorun'; #{plugins}", "require 'factory_bot'; require 'minitest/autorun'"].each do |start|
      out = in_bundle("#{start}; puts 'ran'")

      assert_match(/\Aran\nfast_rspec: upstream minitest is.* the first line of .*test_helper\.rb\. .*\n\z/, out)
    end
  end

  # Under upstream's framework these may be all that is loaded of us.
  def test_every_part_that_works_without_our_frameworks_brings_the_warning_along
    %w[simplecov webmock vcr faker factory_bot database_cleaner/core rspec/mocks].each do |feature|
      out, = Open3.capture2e(RbConfig.ruby, *PATHS, '-r', feature, '-e', 'p FastRspec::Upstream')

      assert_equal "FastRspec::Upstream\n", out, feature
    end
  end

  def test_nobody_hears_of_us_without_us_in_the_bundle
    script = "require 'minitest/autorun'; require '#{ROOT}/lib/compat/minitest/fast_rspec_plugin'"
    with_upstream('minitest/autorun.rb' => RUNNING_MINITEST) do |dir|
      out, = Open3.capture2e(Bundler.unbundled_env, RbConfig.ruby, "-I#{dir}", '-e', script, unsetenv_others: true)

      assert_empty out
    end
  end

  # What our workers cover would be missing from the report of upstream's SimpleCov.
  def test_a_battery_that_upstream_loaded_first_is_reported_and_left_alone
    out = in_bundle(<<~RUBY)
      require 'simplecov'
      require 'fast_rspec/base'
      FastRspec::Batteries.install!(seed: 1)
      p SimpleCov::UPSTREAM
    RUBY

    assert_match(/\Afast_rspec: simplecov came from upstream's gem.* missing from its report\. .*\ntrue\n\z/, out)
  end

  # Minitest 5 finds and loads our plugin files; they must not bring our Minitest in on top.
  def test_plugins_keep_out_of_upstreams_minitest
    upstream = 'module Minitest; VERSION = "5.27.0"; class Runnable; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      script = "Dir['#{ROOT}/lib/compat/minitest/*_plugin.rb'].each { |file| require file }; p Minitest.constants.sort"
      out, = Open3.capture2e(no_gems(dir), RbConfig.ruby, *PATHS, "-I#{dir}", '-rupstream', '-e', script)

      assert_equal "[:Runnable, :VERSION]\n", out
    end
  end

  # Nor our load path, where a later `require 'rspec/core'` would find ours.
  def test_plugins_leave_the_load_path_of_upstreams_minitest_alone
    upstream = 'module Minitest; VERSION = "5.27.0"; class Runnable; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      script = "before = $LOAD_PATH.dup\n" \
               "Dir['#{ROOT}/lib/compat/minitest/*_plugin.rb'].each { |file| require file }\n" \
               'p [$LOAD_PATH == before, defined?(FastRspec::Batteries)]'
      out, = Open3.capture2e(no_gems(dir), RbConfig.ruby, "-I#{dir}", '-rupstream', '-e', script)

      assert_equal "[true, nil]\n", out
    end
  end

  private

  # A bundle of path gems, so nothing is installed: ours, and one that needs what we replace.
  def in_bundle(script) = with_bundle { |run| run.call('-e', script) }

  # `lines` are more of the Gemfile. The first run writes the lockfile, later ones find it.
  def with_bundle(lines = '', more = {})
    files = { 'Gemfile' => "gem 'fast_rspec', path: '#{ROOT}'\ngem 'reporters', path: 'vendor'\n#{lines}",
              'vendor/reporters/reporters.gemspec' => gemspec('reporters', needs: %w[minitest simplecov]),
              'vendor/minitest/minitest.gemspec' => gemspec('minitest', version: '5.27.0'),
              'vendor/minitest/lib/minitest.rb' => RUNNING_MINITEST,
              'vendor/minitest/lib/minitest/autorun.rb' => "require 'minitest'",
              'vendor/simplecov/simplecov.gemspec' => gemspec('simplecov'),
              'vendor/simplecov/lib/simplecov.rb' => 'module SimpleCov; UPSTREAM = true; end', **more }
    with_upstream(files) do |dir|
      env = Bundler.unbundled_env.merge('BUNDLE_GEMFILE' => "#{dir}/Gemfile")
      yield lambda { |*command|
        Open3.capture2e(env, RbConfig.ruby, '-rbundler/setup', *command, unsetenv_others: true, chdir: dir).first
      }
    end
  end

  # In place of ours, the plugin of another gem would be loaded.
  def no_gems(dir) = { 'GEM_HOME' => dir, 'GEM_PATH' => dir }

  def gemspec(name, version: '1.0.0', needs: [])
    <<~RUBY
      Gem::Specification.new do |spec|
        spec.name = '#{name}'
        spec.version = '#{version}'
        spec.summary = spec.author = 'test'
        #{needs.map { |gem| "spec.add_dependency '#{gem}'" }.join("\n  ")}
      end
    RUBY
  end

  def with_upstream(files)
    Dir.mktmpdir do |dir|
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
        File.write("#{dir}/#{name}", content)
      end
      yield dir
    end
  end
end
