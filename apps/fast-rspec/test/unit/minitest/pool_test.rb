# frozen_string_literal: true

require 'json'
require_relative 'support/runs'

class MinitestPoolTest < Minitest::Test
  include MinitestRuns::Assertions

  PASSING = <<~RUBY
    class A < Minitest::Test; def test_a = assert(true); end
    class B < Minitest::Test; def test_b = assert(true); end
  RUBY
  FAILING = <<~RUBY
    ORDER = []
    8.times do |number|
      Object.const_set("Leak\#{number}", Class.new(Minitest::Test) do
        define_method(:test_order) { ORDER << number }
      end)
    end
    class VictimTest < Minitest::Test
      def test_fails = flunk("after \#{ORDER.join(',')}")
    end
  RUBY

  def test_serial_fork_and_thread_runs_report_the_same # rubocop:disable Minitest/MultipleAssertions
    expected, serial = mixed(workers: 0)

    assert_equal %w[. E F S], expected.first.map { |seen| seen[3] }.uniq.sort
    %w[fork thread].each do |pool|
      actual, run = mixed(workers: 4, pool: pool)

      assert_equal expected, actual
      assert_equal serial.totals, run.totals
      assert_failed run
    end
  end

  def test_after_run_and_plain_output_happen_once # rubocop:disable Minitest/MultipleAssertions
    code = "#{PASSING}\nMinitest.after_run { puts 'after run' }"
    run = MinitestRuns.suite(code, '--seed', '1', workers: 2)

    assert_passed run
    assert_equal 1, run.out.scan('after run').size
    assert_equal '2 runs, 2 assertions, 0 failures, 0 errors, 0 skips', run.totals
    refute_includes run.out, 'Reproduce'
  end

  def test_a_worker_that_dies_shutting_down_fails_the_run
    skip unless Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

    die = 'FastRspec::Runner::Hooks.on(:worker_exit, :die) { |id| exit!(7) if id == 1 }'
    run = MinitestRuns.suite("#{PASSING}\n#{die}", workers: 2)

    assert_failed run
    assert_equal '3 runs, 2 assertions, 0 failures, 1 errors, 0 skips', run.totals
    assert_includes run.out, 'while shutting down'
  end

  def test_only_a_parallel_failure_prints_how_to_repeat_it # rubocop:disable Minitest/MultipleAssertions
    serial = MinitestRuns.suite(FAILING, '--seed', '5')
    parallel = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2)

    refute_includes serial.out, 'Reproduce'
    lines = parallel.out.lines

    assert_equal 1, lines.grep(/^Reproduce: /).size
    assert lines.last.start_with?('Reproduce: ')
    assert_includes lines.last, 'SEED=5'
  end

  # The victim's message holds the numbers of the classes its worker ran before it.
  def test_the_printed_sequence_repeats_what_the_worker_ran
    first = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2)
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal first.out[/^after.*/], again.out[/^after.*/]
    assert_equal sequence.split('|').size, again.totals.to_i
    refute_includes again.out, 'Reproduce'
  end

  # The worker ran the class's tests one after the other, in its own thread.
  def test_a_replay_runs_parallel_tests_inline
    code = <<~RUBY
      class Par < Minitest::Test
        parallelize_me!
        2.times { |n| define_method("test_\#{n}") { assert Thread.current.equal?(Thread.main) } }
      end
      class Other < Minitest::Test; 10.times { |n| define_method("test_\#{n}") { pass } }; end
    RUBY
    run = MinitestRuns.suite(code, workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => 'Par' })

    assert_passed run
    assert_equal '2 runs, 2 assertions, 0 failures, 0 errors, 0 skips', run.totals
  end

  def test_an_error_after_a_class_has_run_fails_the_run
    code = "#{PASSING}\nclass A; def self.run_suite(...) = super.tap { raise 'after all' }; end"
    %w[fork thread].each do |pool|
      run = MinitestRuns.suite(code, workers: 2, pool: pool)

      assert_failed run
      assert_equal '3 runs, 2 assertions, 0 failures, 1 errors, 0 skips', run.totals
      assert_includes run.out, 'after all'
    end
  end

  def test_a_reporter_stops_the_run_with_interrupt
    code = <<~RUBY
      class FailFast < Minitest::AbstractReporter
        def record(result) = (raise Interrupt unless result.passed?)
        def passed? = false
      end
      module Plugin; def self.minitest_plugin_init(_) = Minitest.reporter << FailFast.new; end
      Minitest.register_plugin Plugin
      60.times do |n|
        Object.const_set("Slow\#{n}", Class.new(Minitest::Test) { define_method(:test_it) { sleep 0.02; flunk } })
      end
    RUBY
    %w[fork thread].each do |pool|
      run = MinitestRuns.suite(code, workers: 2, pool: pool)

      assert_failed run
      assert_includes run.err, 'Interrupted. Exiting...'
      assert_equal 1, run.totals.to_i
    end
  end

  def test_a_dying_worker_fails_its_tests_only
    skip 'a thread cannot die alone' unless Process.respond_to?(:fork)

    code = "#{PASSING}\nclass Crash < Minitest::Test; def test_it = Process.kill(:KILL, Process.pid); end"
    run = MinitestRuns.suite(code, workers: 2)

    assert_equal '3 runs, 2 assertions, 0 failures, 1 errors, 0 skips', run.totals
    assert_includes run.out, 'result not reported'
  end

  def test_exit_in_a_test_fails_that_test_and_the_rest_still_run
    code = "#{PASSING}\nclass Quits < Minitest::Test; def test_1 = exit; def test_2 = pass; def test_3 = pass; end"
    run = MinitestRuns.suite(code, workers: 2)

    assert_equal '5 runs, 4 assertions, 0 failures, 1 errors, 0 skips', run.totals
    assert_includes run.out, 'SystemExit'
  end

  def test_a_run_started_by_a_test_stays_in_its_process
    code = <<~RUBY
      #{PASSING}
      class Inner < Minitest::Test
        def test_pid = assert_equal(PID.first, Process.pid)
      end
      Minitest::Runnable.runnables.delete(Inner)
      PID = []
      class Outer < Minitest::Test
        def test_nested
          PID << Process.pid
          Minitest::Runnable.runnables.replace([Inner])
          out, = capture_io { @passed = Minitest.run(%w[--seed 1]) }
          assert @passed, out
        end
      end
    RUBY
    run = MinitestRuns.suite(code, workers: 3)

    assert_passed run
  end

  # ActiveSupport's `parallelize` does this.
  def test_an_executor_set_by_the_user_is_used_as_upstream_would
    code = <<~RUBY
      class Mine < Minitest::Parallel::Executor
        def <<(job) = (puts "mine: \#{job[1]}"; super)
      end
      Minitest.parallel_executor = Mine.new(2)
      Minitest::Test.parallelize_me!
      #{PASSING}
    RUBY
    run = MinitestRuns.suite(code, workers: 2)

    assert_passed run
    assert_equal %w[test_a test_b], run.out.scan(/mine: (\w+)/).flatten.sort
  end

  def test_threads_run_undeclared_classes_alone
    code = <<~RUBY
      RUNNING = []
      4.times do |n|
        Object.const_set("Alone\#{n}", Class.new(Minitest::Test) do
          define_method(:test_it) do
            RUNNING << n
            sleep 0.02
            assert_equal [n], RUNNING
            RUNNING.delete(n)
          end
        end)
      end
    RUBY
    run = MinitestRuns.suite(code, workers: 4, pool: 'thread')

    assert_passed run
  end

  private

  def mixed(**)
    Dir.mktmpdir do |dir|
      report = File.join(dir, 'report.json')
      code = "load #{File.expand_path('support/test_mixed_suite.rb', __dir__).inspect}"
      run = MinitestRuns.suite(code, '--seed', '42', env: { 'MIXED_SUITE_REPORT' => report }, **)

      assert_operator File, :file?, report, run.err
      [JSON.parse(File.read(report)), run]
    end
  end
end
