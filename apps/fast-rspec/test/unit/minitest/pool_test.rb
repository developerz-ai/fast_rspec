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
    assert_match(/FAST_RSPEC_WORKERS=1, a serial run\?/, lines[-2])
  end

  # As here: test_helper clears RUBYOPT, which would load Bundler in each process that a test starts.
  def test_a_bundled_run_is_repeated_in_the_bundle_whatever_became_of_rubyopt
    bundled = MinitestRuns.suite("module Bundler; end\n#{FAILING}", workers: 2, env: { 'BUNDLE_GEMFILE' => 'Gemfile' })
    plain = MinitestRuns.suite(FAILING, workers: 2)

    assert_match(/^Reproduce: .* bundle exec /, bundled.out)
    refute_includes plain.out, 'bundle exec'
  end

  # Two classes with one file between them: only one can have it at a time.
  def test_a_failure_that_needs_its_neighbours_says_so_when_repeated
    skip 'threads run these classes one after the other' unless Process.respond_to?(:fork)

    code = <<~RUBY
      module Tests
        def test_file
          File.open('shared', File::CREAT | File::EXCL).close
          sleep 1
          File.delete('shared')
          pass
        end
      end
      class A < Minitest::Test; include Tests; end
      class B < Minitest::Test; include Tests; end
    RUBY
    first = MinitestRuns.suite(code, workers: 2, clashes: true)
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(code, workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal '2 runs, 2 assertions, 0 failures, 0 errors, 0 skips', first.totals
    assert_passed again
    assert_match(/\APassed without the other workers: /, again.out.lines.last)
  end

  # The victim's message holds the numbers of the classes its worker ran before it.
  def test_the_printed_sequence_repeats_what_the_worker_ran
    first = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: { 'FAST_RSPEC_CONFIRM' => '0' })
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal first.out[/^after.*/], again.out[/^after.*/]
    assert_equal sequence.split('|').size, again.totals.to_i
    refute_includes again.out, 'Reproduce'
  end

  # The log says that one test takes nearly all of the time: it gets a slice to itself. Positions
  # name a slice, so that it is the same one whatever a log says by then.
  def test_a_class_is_sliced_by_the_time_its_tests_take # rubocop:disable Minitest/MultipleAssertions
    code = <<~RUBY
      require 'fileutils'
      FileUtils.mkdir_p('tmp/fast_rspec')
      File.write('tmp/fast_rspec/runtime.log', "10.0\\t9\\t-\\tsuite.rb\\tPar\\n\\t9.2\\ttest_4\\n")
      class Par < Minitest::Test
        parallelize_me!
        def ran = Thread.current[:ran] ||= [] # by worker, which may be a thread
        9.times { |n| define_method("test_\#{n}") { ran << n; flunk("ran \#{ran.join(',')}") if n == 4 } }
      end
    RUBY
    first = MinitestRuns.suite(code, '--seed', '3', workers: 2)
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(code, '--seed', '3', workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal '9 runs, 1 assertions, 1 failures, 0 errors, 0 skips', first.totals
    assert_match(/^ran 4$/, first.out)
    assert_match(/\APar\[(\d)-\1\]\z/, sequence)
    assert_equal '1 runs, 1 assertions, 1 failures, 0 errors, 0 skips', again.totals
  end

  # The file of a gem that defines the tests changes its path with every version.
  def test_the_log_files_a_class_under_its_own_file
    code = <<~RUBY
      Dir.mkdir('tmp')
      File.write('gem.rb', "module Tests; def test_it = sleep(0.02); end")
      require './gem'
      class Named < Minitest::Test; include Tests; end
      class Invoice; end
      describe(Invoice) { include Tests }
      Minitest.after_run { puts File.readlines('tmp/fast_rspec/runtime.log').drop(1).map { |line| line.split("\\t").last(2).join(' ') } }
    RUBY
    out = MinitestRuns.suite(code, workers: 2).out

    assert_match(/^suite.rb Named$/, out)
    assert_match(/^\S*gem.rb Invoice$/, out)
  end

  # Upstream does not wait for the test either, and reports those before it.
  def test_an_interrupt_ends_the_test_that_is_running
    skip unless Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

    code = <<~RUBY
      parent = Process.pid
      %w[A B].each do |name|
        Object.const_set(name, Class.new(Minitest::Test) do
          def self.run_order = :alpha
          def test_1 = nil
          define_method(:test_2) { name == 'A' ? sleep(0.5) && Process.kill('INT', parent) && sleep(30) : sleep(30) }
          def test_3 = nil
        end)
      end
    RUBY
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    run = MinitestRuns.suite(code, workers: 2)

    assert_failed run
    assert_equal '2 runs, 0 assertions, 0 failures, 0 errors, 0 skips', run.totals
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 25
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
