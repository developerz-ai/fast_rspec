# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../minitest/support/runs'
require_relative '../rspec_core/support/command'

# Signals of the user, which are for the run, and those that tests send to themselves.
class SignalsTest < Minitest::Test
  include PoolFixtures

  # Workers are given several short units at a time.
  def test_after_an_interrupt_a_worker_begins_nothing_that_it_was_given_before
    skip unless FORK

    parent = Process.pid
    driver = Driver.new((1..40).to_a) do |n|
      Process.kill('INT', parent) && sleep(0.3) if n == 1
      Process.pid
    end
    assert_raises(Interrupt) { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.0001) }

    assert_equal([1], shares(driver).find { |units| units.include?(1) })
  end

  # The word of the parent counts, however late its signal comes.
  def test_a_worker_begins_nothing_between_the_interrupt_and_its_signal
    skip unless FORK

    parent = Process.pid
    driver = Driver.new((1..40).to_a) do |n|
      Process.kill('INT', parent) if n == 1
      sleep 0.1
      Process.pid
    end
    assert_raises(Interrupt) { run_pool(pool_with_late_signals, driver, seconds: 0.0001) }

    assert_equal([1], shares(driver).find { |units| units.include?(1) })
  end

  # Suites that test signal handling send these to themselves, and to processes they fork.
  def test_signals_a_test_sends_are_its_own_business
    skip unless FORK

    { 'TERM' => 'SIGTERM', 'INT' => '' }.each do |signal, message|
      driver = fork_run(%i[itself child]) do |target|
        target == :child ? child_ended_by(signal) : sent_to_itself(signal)
      end

      assert_equal({ itself: message, child: Signal.list[signal] }, driver.results)
    end
  end

  # Which a test may have stopped for itself, as Timecop does, while the worker waits for a word of the parent.
  def test_an_interrupt_that_a_test_sends_to_itself_while_the_clock_stands_still
    skip unless FORK

    driver = Timeout.timeout(60) do
      fork_run([1, 2]) { Process.stub(:clock_gettime, 1000.0) { sent_to_itself('INT') } }
    end

    assert_equal({ 1 => '', 2 => '' }, driver.results)
  end

  private

  def pool_with_late_signals
    late = Module.new do
      def signal(name, *)
        sleep 0.3 if name == 'INT'
        super
      end
    end
    pool = FastRspec::Runner::ForkPool.new(2)
    pool.define_singleton_method(:supervisor_of) { |*args, **options| super(*args, **options).extend(late) }
    pool
  end

  def sent_to_itself(signal)
    Process.kill(signal, Process.pid) && sleep
  rescue SignalException => e
    e.message
  end

  def child_ended_by(signal)
    child = fork { $stderr.reopen(File::NULL) && sleep }
    sleep 0.1 # until it does
    Process.kill(signal, child)
    Process.wait2(child).last.termsig
  end
end

# The same of whole runs.
class SignalsCommandTest < Minitest::Test
  include RSpecCore::Command

  # As upstream has it, a test may rescue it; one that does not would end a serial run.
  def test_a_minitest_test_that_interrupts_its_process
    skip unless Process.respond_to?(:fork)

    code = <<~RUBY
      class A < Minitest::Test
        i_suck_and_my_tests_are_order_dependent!
        def interrupt = Process.kill(:INT, Process.pid) && sleep(1)
        def test_1 = assert_raises(Interrupt) { interrupt }
        def test_2 = flunk('comes after it')
        def test_3 = (interrupt if ENV['ALSO'])
      end
      class B < Minitest::Test; def test_b = pass; end
    RUBY
    totals = [nil, '1'].map { |also| MinitestRuns.suite(code, workers: 2, env: { 'ALSO' => also }).totals }

    assert_equal ['4 runs, 3 assertions, 1 failures, 0 errors, 0 skips',
                  '4 runs, 3 assertions, 1 failures, 1 errors, 0 skips'], totals
  end

  # There the process is everybody's.
  def test_a_minitest_test_that_interrupts_all_threads
    run = MinitestRuns.suite(<<~RUBY, workers: 2, pool: 'thread')
      class A < Minitest::Test
        parallelize_me!
        def test_a = assert_raises(Interrupt) { Process.kill(:INT, Process.pid) && sleep(1) }
      end
      class B < Minitest::Test; def test_b = flunk('not run any more'); end
    RUBY

    refute_predicate run, :success?
    refute_includes run.out, 'not run any more'
  end

  # RSpec has a handler: to it that is a Ctrl-C.
  def test_an_rspec_example_that_interrupts_its_process
    skip unless Process.respond_to?(:fork)

    spec = <<~RUBY
      RSpec.describe('a') { it('x') { Process.kill(:INT, Process.pid); sleep 0.1 }; it('y') { raise 'too late' } }
      3.times { |i| RSpec.describe("b\#{i}") { it('z') {} } }
    RUBY
    %w[1 3].each do |workers|
      result = run_spec(spec, '--order', 'defined', env: { 'FAST_RSPEC_WORKERS' => workers })

      assert_equal 1, result.status
      assert_includes result.out, '1 example, 0 failures'
      assert_includes result.err, 'RSpec is shutting down'
    end
  end
end
