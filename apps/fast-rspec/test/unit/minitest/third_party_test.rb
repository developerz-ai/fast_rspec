# frozen_string_literal: true

require_relative 'support/runs'

# What minitest-reporters, minitest-hooks, test-prof and minitest-parallel_fork need from the
# pool, checked with the parts of their code that depend on it.
class MinitestThirdPartyTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include MinitestRuns::Assertions

  # As minitest-reporters does it.
  REPORTERS = <<~RUBY
    module Minitest::Reporters
      class << self; attr_accessor :reporters; end
    end
    class Announcer < Minitest::AbstractReporter
      def before_test(test) = puts("before \#{test.class}#\#{test.name} \#{Process.pid == PARENT}")
      def after_test(test) = puts("after \#{test.name} \#{test.assertions.positive?}")
      def record(result) = puts("record \#{result.name}")
    end
    PARENT = Process.pid
    Minitest::Reporters.reporters = [Announcer.new]
    class Minitest::Test
      alias run_without_hooks run
      def run
        Minitest::Reporters.reporters&.each { |reporter| reporter.before_test(self) }
        result = run_without_hooks
        Minitest::Reporters.reporters&.each { |reporter| reporter.after_test(self) }
        result
      end
    end
    module Plugin; def self.minitest_plugin_init(_) = Minitest.reporter << Minitest::Reporters.reporters.first; end
    Minitest.register_plugin Plugin
  RUBY

  CLASSES = <<~RUBY
    class A < Minitest::Test; def test_a = pass; end
    class B < Minitest::Test; def test_b = pass; end
  RUBY

  FORKED = <<~RUBY
    require 'minitest/parallel_fork'
    Minitest.before_parallel_fork { puts 'before' }
    Minitest.after_parallel_fork { |number| puts "after \#{number}" }
    6.times do |number|
      Object.const_set("Class\#{number}", Class.new(Minitest::Test) do
        60.times { |test| define_method("test_\#{test}") { sleep 0.0005 } }
      end)
    end
  RUBY

  def test_hooks_around_a_test_run_in_the_parent_before_its_result
    [[0, 'fork'], [2, 'fork'], [2, 'thread']].each do |workers, pool|
      run = MinitestRuns.suite(REPORTERS + CLASSES, '-q', workers: workers, pool: pool)

      assert_passed run
      assert_equal 1, run.out.scan("before A#test_a true\nafter test_a true\nrecord test_a").size
      assert_equal 1, run.out.scan("before B#test_b true\nafter test_b true\nrecord test_b").size
    end
  end

  # minitest-hooks records a failed before_all without having announced it.
  def test_a_result_without_a_prerecord_stays_without_one
    code = <<~RUBY
      #{CLASSES}
      class Hooked < Minitest::Test
        def self.with_info_handler(*)
          reporter = @reporter
          result = Minitest::Result.new('before_all')
          result.klass, result.time = name, 0.0
          result.failures << Minitest::UnexpectedError.new(RuntimeError.new('broke'))
          reporter.record result
        end
        def self.run_suite(reporter, options = {}) = (@reporter = reporter; super)
        def test_never = flunk
      end
    RUBY
    [0, 2].each do |workers|
      run = MinitestRuns.suite(code, '-v', workers: workers)

      refute_includes run.out, 'Hooked#before_all ='
      assert_equal '3 runs, 2 assertions, 0 failures, 1 errors, 0 skips', run.totals
    end
  end

  def test_filters_that_only_know_upstream_do_not_show_our_frames
    code = <<~RUBY
      Minitest.backtrace_filter = Object.new.tap do |filter|
        def filter.filter(trace) = trace.reject { |line| line.include?('/lib/minitest') }
      end
      class A < Minitest::Test; def test_a = raise('oops'); end
    RUBY
    run = MinitestRuns.suite(code)

    refute_includes run.out, 'fast_rspec/minitest'
    assert_match(/suite.rb:5:in [`'](A#)?test_a'/, run.out) # Ruby < 3.4 and JRuby leave the class out
  end

  def test_measuring_reporters_get_a_run_in_their_own_process
    code = <<~RUBY
      module TestProf; end
      class EventProfReporter < Minitest::AbstractReporter
        def prerecord(*) = @seen = SEEN.size
        def record(_) = (raise 'ran elsewhere' unless SEEN.size == @seen + 1)
      end
      module Plugin; def self.minitest_plugin_init(_) = Minitest.reporter << EventProfReporter.new; end
      Minitest.register_plugin Plugin
      SEEN = []
      class A < Minitest::Test; def test_a = SEEN << 1; end
      class B < Minitest::Test; def test_b = SEEN << 1; end
    RUBY

    assert_passed MinitestRuns.suite(code, workers: 2)
  end

  def test_parallel_fork_hooks_run_once_and_once_per_worker
    skip 'minitest-parallel_fork forks' unless Process.respond_to?(:fork)

    [[nil, nil, 4], ['3', nil, 3], ['3', '2', 2]].each do |ncpu, workers, count|
      run = MinitestRuns.suite(FORKED, env: { 'NCPU' => ncpu, 'FAST_RSPEC_WORKERS' => workers })

      assert_equal 360, run.totals.to_i
      assert_equal 1, run.out.scan('before').size
      assert_equal Array.new(count) { |number| "after #{number}" }, run.out.scan(/after \d/).sort
    end
  end

  def test_parallel_fork_hooks_are_not_for_threads
    run = MinitestRuns.suite(FORKED, workers: 2, pool: 'thread')

    assert_passed run
    refute_includes run.out, 'after '
  end

  def test_parallel_fork_fail_fast_starts_no_further_class
    code = <<~RUBY
      require 'minitest/parallel_fork/fail_fast'
      class Failing < Minitest::Test
        def test_0 = flunk
        50.times { |test| define_method("test_1\#{test}") { pass } }
      end
      30.times { |n| Object.const_set("Slow\#{n}", Class.new(Minitest::Test) { def test_it = sleep(0.05) }) }
    RUBY
    run = MinitestRuns.suite(code, workers: 2)

    assert_failed run
    assert_operator run.totals.to_i, :<, 60
    refute_includes run.err, 'Interrupted'
  end
end
