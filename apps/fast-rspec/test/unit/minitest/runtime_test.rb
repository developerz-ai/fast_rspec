# frozen_string_literal: true

require_relative 'support/runs'

class MinitestRuntimeTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include MinitestRuns::Assertions

  SUITE = <<~RUBY
    class Alpha < Minitest::Test; def test_one = pass; def test_two = pass; end
    class Beta < Minitest::Test; def test_one = pass; end
  RUBY

  # A suite may override any of the class-level entry points of minitest 5 and 6.
  OVERRIDES = <<~RUBY
    class Five < Minitest::Test
      def self.run(reporter, options = {}) = (puts 'suite 5'; super)
      def self.run_one_method(klass, name, reporter) = (puts 'method 5'; super)
      def test_it = pass
    end
    class Six < Minitest::Test
      def self.run_suite(reporter, options = {}) = (puts 'suite 6'; super)
      def self.run(klass, name, reporter) = (puts 'method 6'; super)
      def test_it = pass
    end
  RUBY

  def test_exit_status_follows_the_result
    assert_passed MinitestRuns.suite(SUITE)
    assert_failed MinitestRuns.suite("#{SUITE}\nclass C < Minitest::Test; def test_c = flunk; end")
    assert_failed MinitestRuns.suite("#{SUITE}\nraise 'before the run'")
  end

  FILTERS = {
    %w[-n test_one] => 2, %w[-n Alpha#test_one] => 1, %w[--name /two/] => 1, %w[-i /Alpha/] => 2,
    %w[-e test_one] => 1, %w[-x /Alpha#/] => 1, %w[-n /one/ -x Beta#test_one] => 1
  }.freeze

  # Either takes longer to load than all of Minitest.
  def test_optparse_and_tmpdir_are_not_loaded_for_nothing
    ruby = '$LOADED_FEATURES.grep_v(%r{/lib/fast_rspec/}).join[/optparse|tmpdir|fileutils/]'
    suite = "#{SUITE}\nMinitest.after_run { puts \"loaded: \#{#{ruby}}.\" }"

    assert_includes MinitestRuns.suite(suite).out, 'loaded: .'
    assert_includes MinitestRuns.suite(suite, '-v', '--seed', '3').out, 'loaded: .'
    assert_includes MinitestRuns.suite(suite, '--verb').out, 'loaded: optparse.' # only it knows abbreviations
  end

  # Upstream loads them, and suites count on that.
  def test_the_standard_library_is_there_without_a_require
    code = <<~RUBY
      $VERBOSE = true
      class A < Minitest::Test
        def test_a = Dir.mktmpdir('a') { |dir| FileUtils.touch(File.join(dir, 'b')) }
        def test_b = Tempfile.create { |file| assert_equal(Dir.tmpdir, File.dirname(file.path)) }
        def test_c = [Dir::Tmpname, Etc.nprocessors, StringIO.new.read, OptionParser.new, SimpleDelegator.new(1)]
      end
    RUBY
    run = MinitestRuns.suite(code)

    assert_passed run
    assert_equal '', run.err
  end

  def test_name_filters
    FILTERS.to_a.product([true, false]) do |(args, count), legacy|
      # The Rails plugin, if discovery finds it, has another meaning for -e.
      run = MinitestRuns.suite(SUITE, *args, legacy: legacy, env: { 'MT_NO_PLUGINS' => '1' })

      assert_equal count, run.totals.to_i
    end
  end

  def test_a_filter_that_matches_nothing_fails_with_a_hint
    run = MinitestRuns.suite(SUITE, '-n', 'test_onee')

    assert_failed run
    assert_includes run.err, 'Nothing ran for filter: test_onee'
    assert_includes run.err, 'Did you mean?  test_one'
  end

  def test_so_it_does_in_every_part_of_a_suite
    { '1/1' => 2, '1/2' => 0, '2/2' => 2 }.each do |part, workers|
      run = MinitestRuns.suite(SUITE, '-n', 'test_onee', workers: workers, env: { 'FAST_RSPEC_PARTITION' => part })

      assert_failed run
      assert_includes run.err, 'Nothing ran for filter: test_onee'
    end
  end

  def test_the_seed_decides_the_order
    code = 'class Many < Minitest::Test; 9.times { |n| define_method("test_#{n}") { pass } }; end' # rubocop:disable Lint/InterpolationCheck
    order = ->(*args, **env) { MinitestRuns.suite(code, '-v', *args, env: env).out.scan(/#(test_\d)/) }

    assert_equal order['--seed', '3'], order['--seed', '3']
    assert_equal order['--seed', '3'], order.call('SEED' => '3')
    assert_operator order['--seed', '3'], :!=, order['--seed', '4'] # rubocop:disable Minitest/RefuteEqual -- not in the harness
  end

  def test_entry_points_of_both_versions_are_honoured
    [0, 2].product([true, false]) do |workers, legacy|
      run = MinitestRuns.suite(OVERRIDES, workers: workers, legacy: legacy)

      assert_passed run
      assert_equal ['method 5', 'method 6', 'suite 5', 'suite 6'], run.out.scan(/(?:suite|method) \d/).sort
    end
  end

  # As gems have it that support both versions: 5 calls it for the class, 6 for each test.
  def test_an_entry_point_with_any_arguments_is_called_once
    code = <<~RUBY
      class Any < Minitest::Test
        def self.run(*args) = (puts "any \#{args.size}"; super)
        def test_one = pass
        def test_two = pass
      end
    RUBY

    assert_equal ['any 3', 'any 3'], MinitestRuns.suite(code).out.scan(/any \d/)
    assert_equal ['any 2'], MinitestRuns.suite(code, legacy: true).out.scan(/any \d/)
  end

  # What ActiveSupport 7.2 (run_one_method) and 8.1 (new.run) do in their own workers.
  def test_a_single_method_can_be_run_by_hand
    code = <<~RUBY
      #{SUITE}
      result = Minitest.run_one_method(Alpha, 'test_one')
      Minitest.after_run { puts [result.class, result.klass, result.name, result.assertions].join(' ') }
    RUBY

    assert_includes MinitestRuns.suite(code).out, 'Minitest::Result Alpha test_one 1'
  end

  def test_plugins_are_found_by_minitest5_and_opt_in_later # rubocop:disable Minitest/MultipleAssertions
    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/minitest")
      File.write("#{dir}/minitest/loud_plugin.rb", <<~RUBY)
        def Minitest.plugin_loud_options(opts, options) = opts.on('--loud') { options[:loud] = true }
        def Minitest.plugin_loud_init(options) = puts("loud: \#{options[:loud].inspect}")
      RUBY
      code = "$LOAD_PATH.unshift #{dir.inspect}\n#{SUITE}"

      assert_includes MinitestRuns.suite(code, '--loud', legacy: true).out, 'loud: true'
      refute_includes MinitestRuns.suite(code, '--no-plugins', legacy: true).out, 'loud:'
      refute_includes MinitestRuns.suite(code).out, 'loud:'
      assert_includes MinitestRuns.suite("#{code}\nMinitest.load :loud", '--loud').out, 'loud: true'
      # Rails loads its plugin by name wherever that is possible, also where discovery finds it too.
      by_name = "#{code}\nMinitest.load :loud if Minitest.respond_to?(:load)"

      assert_equal 1, MinitestRuns.suite(by_name, legacy: true).out.scan('loud:').size
    end
  end

  def test_minitest6_repeats_the_option_that_does_nothing
    run = MinitestRuns.suite(SUITE, '--no-plugins', '--seed', '3')

    assert_includes run.out, "Run options: --no-plugins --seed 3\n"
    assert_includes run.err, '--no-plugins is a no-op'
  end

  def test_expecting_nil_fails_but_only_warns_in_minitest5
    code = 'class A < Minitest::Test; def test_nil = assert_equal(nil, nil); end'
    modern = MinitestRuns.suite(code)
    legacy = MinitestRuns.suite(code, legacy: true)

    assert_includes modern.out, 'Use assert_nil if expecting nil.'
    assert_passed legacy
    assert_includes legacy.err, 'suite.rb:2: warning: DEPRECATED: Use assert_nil if expecting nil.'
  end

  def test_benchmarks_print_their_times
    code = <<~RUBY
      require 'minitest/benchmark'
      class BenchIt < Minitest::Benchmark
        def self.bench_range = [1, 2]
        def bench_nothing = assert_performance(->(_sizes, times) { assert_equal 2, times.size }) { |_n| nil }
      end
    RUBY
    run = MinitestRuns.suite(code, workers: 2)

    assert_passed run
    assert_equal 1, run.out.scan(/^bench_nothing(?:\t +0\.\d+){2}$/).size
  end
end
