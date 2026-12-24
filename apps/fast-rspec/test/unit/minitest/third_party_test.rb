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

  # Its hooks fill a table that its reporter reads and uploads.
  BUILDKITE = <<~RUBY
    module Buildkite; module TestCollector; module MinitestPlugin
      TRACES = {}
      def before_setup = (super; TRACES[name] = Process.pid)
      class Reporter < Minitest::StatisticsReporter
        def record(result) = (super; (@sent ||= []) << TRACES[result.name])
        def report = (super; puts("sent \#{@sent.compact.size} of \#{count}") if @sent)
      end
    end; end; end
    Minitest::Test.include Buildkite::TestCollector::MinitestPlugin
    module Plugin
      def self.minitest_plugin_init(options)
        Minitest.reporter << Buildkite::TestCollector::MinitestPlugin::Reporter.new(options[:io], options)
      end
    end
    Minitest.register_plugin Plugin
    6.times { |i| Object.const_set("C\#{i}", Class.new(Minitest::Test) { define_method("test_\#{i}") { sleep 0.02 } }) }
  RUBY

  def test_a_reporter_that_shares_memory_with_the_tests_works_beside_them
    [[0, 'fork'], [2, 'fork'], [2, 'thread']].each do |workers, pool|
      sent = MinitestRuns.suite(BUILDKITE, workers: workers, pool: pool).out.scan(/sent (\d+) of (\d+)$/)

      assert_equal [6, 6], sent.map { |counts| counts.map(&:to_i) }.transpose.map(&:sum), "#{workers} #{pool}"
    end
  end

  # Which to such a service are two executions of a flaky test.
  def test_it_hears_of_both_runs_of_a_test_that_passed_alone
    skip 'threads share the memory' unless Process.respond_to?(:fork)

    code = <<~RUBY
      #{BUILDKITE}
      class Buildkite::TestCollector::MinitestPlugin::Reporter
        def record(result) = (super; puts("told \#{result.name} \#{result.result_code}"))
      end
      class Clash < Minitest::Test
        def test_clash = (sleep 0.02; Dir.mkdir('first') && flunk unless Dir.exist?('first'))
      end
    RUBY
    run = MinitestRuns.suite(code, workers: 2, clashes: true)

    assert_passed run
    assert_equal %w[. F], run.out.scan(/told test_clash (.)/).flatten.sort
  end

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

  # As minitest-rg does it: an IO of its own, with no more of IO's interface than upstream uses.
  def test_the_reporters_io_is_only_asked_for_what_upstream_asks
    code = <<~RUBY
      class Marking
        def initialize(io) = @io = io
        def print(text) = @io.print("<\#{text}>")
        def puts(text = nil) = text ? @io.puts("| \#{text}") : @io.puts
      end
      module Plugin
        def self.minitest_plugin_init(options)
          io = options[:io] = Marking.new(options[:io])
          Minitest.reporter.reporters.each { |reporter| reporter.io = io }
        end
      end
      Minitest.register_plugin Plugin
      #{CLASSES}
      class C < Minitest::Test; def test_c = flunk; end
    RUBY
    run = MinitestRuns.suite(code, '--seed', '7', workers: 2, env: { 'FAST_RSPEC_CONFIRM' => '0' })

    assert_match(/\A\| Run options: --seed 7\n\n\| # Running:\n\n(?:<[.F]>){3}\n\n\| Finished/, run.out, run.err)
    assert_match(/^\| 3 runs, .*\n\n\| The command repeats .*\nReproduce: /, run.out)
  end

  # As minitest-proveit does it.
  def test_gems_can_add_to_the_methods_around_a_test
    code = <<~RUBY
      class Minitest::Test
        SETUP_METHODS << 'announce'
        TEARDOWN_METHODS << 'proven?'
        def announce = @announced = true
        def proven? = (flunk 'unproven' if @announced && failures.empty? && assertions.zero?)
      end
      #{CLASSES}
      class Idle < Minitest::Test; def test_nothing = nil; end
    RUBY
    run = MinitestRuns.suite(code)

    assert_equal '3 runs, 3 assertions, 1 failures, 0 errors, 0 skips', run.totals
    assert_includes run.out, 'unproven'
  end

  def test_the_first_reporter_need_not_have_an_io
    code = <<~RUBY
      class Tally < Minitest::AbstractReporter; end
      module Plugin; def self.minitest_plugin_init(_) = Minitest.reporter.reporters.unshift(Tally.new); end
      Minitest.register_plugin Plugin
      #{CLASSES}
    RUBY

    assert_passed MinitestRuns.suite(code, workers: 2)
  end

  # minitest-global_expectations brings its own `current` to minitest 6. With ours on top the
  # assertions of minitest-hooks' hooks went to the wrong test, or to none.
  def test_the_running_spec_is_tracked_for_minitest_5_only
    code = <<~RUBY
      describe('a') { it('b') { p [Minitest::Spec.respond_to?(:current), Thread.current[:current_spec].equal?(self)] } }
    RUBY

    assert_includes MinitestRuns.suite(code).out, '[false, false]'
    assert_includes MinitestRuns.suite(code, legacy: true).out, '[true, true]'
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

  # maxitest replaces the constant. The trace still ends where the test was called.
  def test_our_filter_works_without_its_constant
    code = <<~RUBY
      Minitest::BacktraceFilter.send(:remove_const, :MT_RE)
      Minitest::BacktraceFilter::MT_RE = /nothing/
      class A < Minitest::Test
        def run = [1].map { super }.first
        def test_a = raise('oops')
      end
    RUBY

    assert_equal 1, MinitestRuns.suite(code).out.scan('suite.rb:').size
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

  # Knapsack writes its report from the memory of the process that ran the tests.
  def test_a_run_that_is_measured_keeps_one_process
    skip 'threads share the memory' unless Process.respond_to?(:fork)
    code = <<~RUBY
      module Knapsack; end
      PIDS = []
      4.times { |i| Object.const_set("C\#{i}", Class.new(Minitest::Test) { define_method("test_\#{i}") { PIDS << Process.pid } }) }
      Minitest.after_run { puts "ran here: \#{PIDS.count(Process.pid)}" }
    RUBY

    reporting = { 'KNAPSACK_GENERATE_REPORT' => 'true' }

    assert_includes MinitestRuns.suite(code, workers: 2, env: reporting).out, 'ran here: 4'
    assert_includes MinitestRuns.suite(code, workers: 2, pool: 'fork').out, 'ran here: 0'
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

  # wurk counts afterwards whether each of them has left its coverage.
  def test_every_worker_of_parallel_fork_starts_however_little_there_is_to_run
    skip 'minitest-parallel_fork forks' unless Process.respond_to?(:fork)

    code = <<~RUBY
      require 'minitest/parallel_fork'
      Minitest.after_parallel_fork { |number| puts "after \#{number} of \#{Minitest.parallel_fork_number}" }
      class Only < Minitest::Test; def test_it = pass; end
    RUBY
    [['1', nil, 1], ['3', nil, 3], ['3', '2', 2], ['3', '1', 0]].each do |ncpu, workers, count|
      run = MinitestRuns.suite(code, env: { 'NCPU' => ncpu, 'FAST_RSPEC_WORKERS' => workers })

      assert_passed run
      assert_equal Array.new(count) { |number| "after #{number} of #{count}" }, run.out.scan(/after .*/).sort
    end
  end

  def test_parallel_fork_hooks_are_not_for_threads
    run = MinitestRuns.suite(FORKED, workers: 2, pool: 'thread')

    assert_passed run
    refute_includes run.out, 'after '
  end

  def test_parallel_fork_fail_fast_starts_no_further_class
    skip 'minitest-parallel_fork forks' unless Process.respond_to?(:fork)

    code = <<~RUBY
      require 'minitest/parallel_fork/fail_fast'
      class Failing < Minitest::Test
        def test_0 = flunk
        50.times { |test| define_method("test_1\#{test}") { pass } }
      end
      30.times { |n| Object.const_set("Slow\#{n}", Class.new(Minitest::Test) { def test_it = sleep(0.5) }) }
    RUBY
    run = MinitestRuns.suite(code, workers: 2)

    assert_failed run
    assert_operator run.totals.to_i, :<, 60
    refute_includes run.err, 'Interrupted'
  end
end
