# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tempfile'
require 'tmpdir'

# Every pool must deliver the same results as a serial run; only the process pools can lose one.
class PoolTest < Bootstrap::Test
  class Driver
    attr_reader :units, :results, :crashes, :farewells, :receivers

    def initialize(units, &work)
      @units = units
      @work = work
      @results = {}
      @crashes = {}
      @farewells = []
    end

    def id(unit) = unit.to_s
    def weight(_unit) = 1
    def exclusive?(unit) = unit == :alone
    def boot(id) = Thread.current.thread_variable_set(:pool_test_slot, id)
    def call(unit) = @work.call(unit)
    def shutdown = [FastRspec::Runner.worker_id, Thread.current.thread_variable_get(:pool_test_slot)]
    def finished(payload, _worker) = @farewells << payload

    def result(unit, payload, _worker)
      (@receivers ||= []) << Thread.current
      @results[unit] = payload
      :stop if payload == :stop
    end

    def crashed(unit, reason, _worker) = @crashes[unit] = reason
  end

  FORK = Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

  def run_pool(pool, driver)
    log = FastRspec::Runner::RuntimeLog.new(nil)
    pool.run(driver, FastRspec::Runner::Scheduler.new(driver, log))
    driver
  end

  def pools
    list = [FastRspec::Runner::SerialPool.new, FastRspec::Runner::ThreadPool.new(3)]
    list << FastRspec::Runner::ForkPool.new(3) if FORK
    list
  end

  def test_every_pool_returns_every_payload
    pools.each do |pool|
      driver = run_pool(pool, Driver.new((1..50).to_a) { |n| n * 2 })

      assert_equal (1..50).to_h { |n| [n, n * 2] }, driver.results.sort.to_h
      assert_equal pool.size, driver.farewells.size
    end
  end

  # The other workers hold their unit until the stop has been answered, so any further result
  # would come from a unit dispatched after it.
  def test_stop_ends_dispatch
    pools.each do |pool|
      Dir.mktmpdir do |dir|
        stopped = File.join(dir, 'stopped')
        driver = Driver.new((1..500).to_a) do |n|
          next :stop if n == 1

          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
          sleep(0.005) until File.exist?(stopped) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        end
        driver.define_singleton_method(:result) do |*args|
          super(*args).tap do |answer|
            FileUtils.touch(stopped) if answer
          end
        end
        run_pool(pool, driver)

        assert_operator driver.results.size, :<=, pool.size, pool.class
      end
    end
  end

  def test_threads_boot_run_and_shut_down_on_their_own_thread
    driver = Driver.new([:alone, *1..20]) { Thread.current.thread_variable_get(:pool_test_slot) }
    run_pool(FastRspec::Runner::ThreadPool.new(3), driver)

    assert_equal [true], driver.farewells.map { |worker, slot| worker == slot }.uniq
    refute_nil driver.results[:alone]
    assert_nil FastRspec::Runner.worker_id
  end

  def test_threads_deliver_results_on_the_calling_thread
    driver = run_pool(FastRspec::Runner::ThreadPool.new(3), Driver.new([:alone, *1..20]) { |n| n })

    assert_equal [Thread.current], driver.receivers.uniq
  end

  def test_a_unit_that_ends_its_thread_is_reported_and_the_rest_still_run
    driver = Driver.new((1..10).to_a) do |n|
      { 3 => -> { Thread.exit }, 4 => -> { raise 'boom' } }.fetch(n, lambda {
        n
      }).call
    end
    run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

    assert_equal [3, 4], driver.crashes.keys.sort
    assert_includes driver.crashes[4], 'boom'
    assert_equal 8, driver.results.size
  end

  def test_exit_and_errors_in_a_unit_cost_that_unit_only
    actions = { 2 => -> { exit }, 3 => -> { raise 'boom' } }
    [false, true].each do |alone|
      driver = Driver.new([1, 2, 3, 4]) { |n| actions.fetch(n, -> { n }).call }
      driver.define_singleton_method(:exclusive?) { |_unit| alone }
      run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

      assert_equal([[1, 4], [2, 3]], [driver.results, driver.crashes].map { |units| units.keys.sort })
    end
  end

  def test_every_booted_thread_gets_its_exit_hook_even_when_the_run_blows_up
    booted = Thread::Queue.new
    left = Thread::Queue.new
    FastRspec::Runner::Hooks.on(:worker_boot, :test) { |id| booted << id }
    FastRspec::Runner::Hooks.on(:worker_exit, :test) { |id| left << id }
    driver = Driver.new((1..9).to_a) { |n| n == 5 ? Thread.exit : n }
    driver.define_singleton_method(:result) { |unit, *| raise 'reporter bug' if unit == 7 }

    assert_raised(RuntimeError) { run_pool(FastRspec::Runner::ThreadPool.new(3), driver) }
    assert_equal booted.size, left.size
  ensure
    %i[worker_boot worker_exit].each { |event| FastRspec::Runner::Hooks.off(event, :test) }
  end

  def test_a_thread_that_exits_while_booting_or_shutting_down_does_not_hang_the_run
    booting = Driver.new([1, 2]) { |n| n }
    booting.define_singleton_method(:boot) { |_id| Thread.exit }
    leaving = Driver.new([1, 2]) { |n| n }
    leaving.define_singleton_method(:shutdown) { Thread.exit }

    assert_raised(FastRspec::Runner::BootError) { run_pool(FastRspec::Runner::ThreadPool.new(2), booting) }
    assert_includes run_pool(FastRspec::Runner::ThreadPool.new(2), leaving).crashes.fetch(nil), 'while shutting down'
  end

  def test_a_unit_raising_epipe_is_reported_once_not_retried
    pools.drop(1).each do |pool|
      with_attempts do |attempt|
        driver = run_pool(pool, Driver.new([1, 2]) { |n| n == 2 ? attempt.call && raise(Errno::EPIPE) : n })

        assert_includes driver.crashes.fetch(2), 'EPIPE'
        assert_equal 1, attempt.call - 1
      end
    end
  end

  def test_a_thread_pool_can_be_reused_after_a_failed_boot
    pool = FastRspec::Runner::ThreadPool.new(2)
    broken = Driver.new([1, 2]) { |n| n }
    broken.define_singleton_method(:boot) { |_id| raise 'no database' }

    assert_raised(FastRspec::Runner::BootError) { run_pool(pool, broken) }
    assert_equal 2, run_pool(pool, Driver.new([1, 2]) { |n| n }).results.size
  end

  def test_driver_callbacks_are_not_inside_a_worker
    ids = []
    driver = Driver.new([:alone, 1, 2]) { |n| n }
    %i[finished result].each { |name| driver.define_singleton_method(name) { |*| (ids << FastRspec::Runner.worker_id) && nil } }
    run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

    assert_equal [nil], ids.uniq
    assert_operator ids.size, :>=, 4
  end

  def test_exclusive_units_run_alone_on_the_calling_thread
    running = Thread::Queue.new
    driver = Driver.new([:alone, *1..20]) do |unit|
      running << unit
      sleep 0.002
      seen = running.size
      running.pop
      [seen, Thread.current == Thread.main] if unit == :alone
    end
    run_pool(FastRspec::Runner::ThreadPool.new(4), driver)

    assert_equal [1, true], driver.results[:alone]
  end

  def test_crashed_unit_is_tried_twice_then_reported
    skip unless FORK

    with_attempts do |attempt|
      driver = fork_run([1, 2, 3]) do |n|
        next n unless n == 2

        attempt.call
        exit!(9)
      end

      assert_equal({ 1 => 1, 3 => 3 }, driver.results.sort.to_h)
      assert_includes driver.crashes.fetch(2), 'exit 9'
      assert_equal 2, attempt.call - 1
    end
  end

  def test_crashed_unit_that_succeeds_on_retry_is_a_result
    skip unless FORK

    driver = run_with_one_crash

    assert_equal [{ 1 => 1, 2 => 2 }, {}], [driver.results.sort.to_h, driver.crashes]
  end

  # The orphan inherits the worker's socket, so its death never shows as end-of-file, while the
  # other worker keeps the parent busy.
  def test_a_dead_worker_is_noticed_while_its_child_holds_the_socket
    skip unless FORK

    driver = Driver.new([2, *3..300]) do |n|
      next sleep(0.01) unless n == 2

      fork { sleep 20 }
      exit!(3)
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)

    assert_equal [2], driver.crashes.keys
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  end

  def test_a_worker_that_dies_shutting_down_fails_the_run
    skip unless FORK

    driver = Driver.new([1, 2]) { |n| n }
    def driver.shutdown = exit!(4)
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)

    assert_includes driver.crashes.fetch(nil), 'while shutting down'
  end

  def test_a_second_interrupt_stops_at_once
    skip unless FORK

    interrupted_twice(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { sleep 30 })
  end

  # Neither blocked units nor a blocking shutdown may keep the run, or a thread, alive.
  def test_a_second_interrupt_stops_threads_at_once
    [1, :alone].each do |unit|
      driver = Driver.new([unit]) { sleep 30 }
      driver.define_singleton_method(:shutdown) { sleep 30 }
      before = Thread.list.size
      interrupted_twice(FastRspec::Runner::ThreadPool.new(2), driver)

      assert_equal before, Thread.list.size
    end
  end

  def interrupted_twice(pool, driver)
    signals = Thread.new { 2.times { sleep(0.4) && Process.kill('INT', Process.pid) } }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    assert_raised(Interrupt) { run_pool(pool, driver) }
    signals.join

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  end

  def test_each_fork_hook_runs_for_replacements_too
    skip unless FORK

    forks = 0
    FastRspec::Runner::Hooks.on(:each_fork, :test) { forks += 1 }
    run_with_one_crash
    FastRspec::Runner::Hooks.off(:each_fork, :test)

    assert_equal 3, forks
  end

  def test_unmarshalable_payload_is_reported_not_swallowed
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { |n| n == 1 ? proc {} : n })

    assert_includes driver.crashes.fetch(1), 'could not be sent'
  end

  def test_boot_failure_raises_in_the_parent
    broken = [-> { raise 'no database' }]
    broken << -> { exit!(5) } if FORK
    broken.each do |boot|
      driver = Driver.new([1, 2]) { |n| n }
      driver.define_singleton_method(:boot) { |_id| boot.call }
      pool = FORK ? FastRspec::Runner::ForkPool.new(2) : FastRspec::Runner::ThreadPool.new(2)

      assert_includes assert_raised(FastRspec::Runner::BootError) { run_pool(pool, driver) }.message, 'worker'
    end
  end

  def test_workers_get_parallel_tests_env_numbers
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new((1..40).to_a) do
      sleep 0.002
      ENV.fetch('TEST_ENV_NUMBER')
    end)

    assert_equal ['', '2'], driver.results.values.uniq.sort
  end

  private

  def assert_raised(error)
    yield
    raise Bootstrap::Failure, "expected #{error}"
  rescue error => e
    e
  end

  def fork_run(units, &) = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new(units, &))

  def run_with_one_crash
    with_attempts do |attempt|
      fork_run([1, 2]) do |n|
        exit!(9) if n == 2 && attempt.call == 1
        n
      end
    end
  end

  # Counts across processes: each call appends a byte and returns the new total.
  def with_attempts
    Tempfile.create('attempts') do |file|
      yield -> { File.open(file.path, 'a') { |io| io.write('.') && io.flush && io.size } }
    end
  end
end
