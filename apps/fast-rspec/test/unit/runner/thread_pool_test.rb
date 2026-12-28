# frozen_string_literal: true

require_relative 'support/pools'

class ThreadPoolTest < Minitest::Test
  include PoolFixtures

  def test_threads_boot_run_and_shut_down_on_their_own_thread
    outer = FastRspec::Runner.worker_id # this test may itself run in a worker
    driver = Driver.new([:alone, *1..20]) { Thread.current.thread_variable_get(:pool_test_slot) }
    run_pool(FastRspec::Runner::ThreadPool.new(3), driver)

    assert_equal [true], driver.farewells.map { |worker, slot| worker == slot }.uniq
    refute_nil driver.results[:alone]
    assert_equal [outer], [FastRspec::Runner.worker_id]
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

  def test_a_callback_that_raises_about_a_dead_thread_does_not_hang_the_run
    driver = Driver.new([1, 2]) { |n| n == 1 ? Thread.exit : n }
    driver.define_singleton_method(:crashed) { |*| raise 'reporter bug' }

    assert_raised(RuntimeError) { run_pool(FastRspec::Runner::ThreadPool.new(2), driver) }
  end

  def test_a_thread_pool_can_be_reused_after_a_failed_boot
    pool = FastRspec::Runner::ThreadPool.new(2)
    broken = Driver.new([1, 2]) { |n| n }
    broken.define_singleton_method(:boot) { |_id| raise 'no database' }

    assert_raised(FastRspec::Runner::BootError) { run_pool(pool, broken) }
    assert_equal 2, run_pool(pool, Driver.new([1, 2]) { |n| n }).results.size
  end

  # Many a suite ends all threads that it finds after a test, and may meet a worker anywhere.
  def test_a_worker_that_is_ended_while_it_waits_costs_no_unit
    driver = Driver.new((1..6).to_a) { |n| n }
    driver.define_singleton_method(:result) do |unit, payload, worker|
      worker.thread.kill.join if unit == 1
      super(unit, payload, worker)
    end
    run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

    assert_equal [(1..6).to_a, {}, []], [driver.results.keys.sort, driver.crashes, driver.failures]
  end

  def test_a_worker_that_is_ended_while_it_boots_is_replaced
    booting = Thread::Queue.new
    boots = 0
    driver = Driver.new([1, 2, 3]) do |n|
      booting.pop.kill if n == 1
      200.times { boots < 3 && sleep(0.01) } # there has to be work left for the next one
      n
    end
    driver.define_singleton_method(:boot) do |id|
      super(id)
      (booting << Thread.current) && sleep if (boots += 1) == 2
    end
    run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

    assert_equal [[1, 2, 3], {}, 3], [driver.results.keys.sort, driver.crashes, boots]
  end

  # One that is ended before its first line, say. Nothing tells of it but that it is gone.
  def test_a_thread_that_vanishes_does_not_hang_the_run
    driver = Driver.new([1, 2, 3]) { |n| n }
    scheduler = FastRspec::Runner::Scheduler.new(driver, FastRspec::Runner::RuntimeLog.new(nil))
    crew = FastRspec::Runner::ThreadCrew.new(1, FastRspec::Runner::Verdicts.new(driver, scheduler))
    threads = 0
    crew.instance_variable_get(:@work).define_singleton_method(:run) { |slot| super(slot) if (threads += 1) > 1 }
    crew.run([0, 1, 2], [])

    assert_equal [[1, 2, 3], {}, 2], [driver.results.keys, driver.crashes, threads]
  end

  def test_an_exception_for_a_worker_that_waits_is_blamed_on_the_unit_it_was_to_run
    driver = Driver.new([1, 2]) { |n| n }
    driver.define_singleton_method(:result) do |unit, payload, worker|
      worker.thread.raise('late') && worker.thread.join if unit == 1
      super(unit, payload, worker)
    end
    run_pool(FastRspec::Runner::ThreadPool.new(1), driver, confirm: false)

    assert_equal [{ 1 => 1 }, { 2 => 'worker 0 died (RuntimeError: late)' }], [driver.results, driver.crashes]
  end

  # Ruby raises both in the main thread, where the test would have been in a serial run. On TruffleRuby that may
  # cut off the report of another result, so there is none.
  def test_what_a_thread_of_a_unit_raises_in_the_main_thread_reaches_that_unit
    others = RUBY_ENGINE == 'truffleruby' ? [] : [*1..6]
    { exits: SystemExit, raises: ArgumentError }.each do |name, error|
      driver = Driver.new([name, *others]) { |unit| unit == name ? rescued(error) { stray(error) } : unit }
      run_pool(FastRspec::Runner::ThreadPool.new(3), driver)

      assert_equal [{}, error, 1 + others.size], [driver.crashes, driver.results[name], driver.results.size]
      assert_includes driver.failures, [name, false]
    end
  end

  def test_what_a_thread_raises_does_not_cut_off_the_report_of_a_result
    skip 'would hold back an Interrupt as well' if RUBY_ENGINE == 'truffleruby'
    [ArgumentError, Driver::Assertion].each do |error|
      driver = Driver.new([1]) { |n| n }
      raising = -> { stray(error) }
      driver.define_singleton_method(:result) { |*result| raising.call && super(*result) }
      run_pool(FastRspec::Runner::ThreadPool.new(1), driver)

      assert_equal({ 1 => 1 }, driver.results)
      assert_equal "#{error}: stray (raised by a thread, maybe another test's)", driver.crashes.fetch(nil)
    end
  end

  # A formatter may send something over the network, say.
  def test_a_time_limit_in_a_callback_holds
    limited = -> { rescued(Timeout::Error) { Timeout.timeout(0.05) { sleep 5 } } }
    driver = Driver.new([1]) { |n| n }
    driver.define_singleton_method(:result) { |unit, _, worker| super(unit, limited.call, worker) }
    run_pool(FastRspec::Runner::ThreadPool.new(1), driver)

    assert_equal({ 1 => Timeout::Error }, driver.results)
  end

  # Its thread is started while the calling one lets no exception through.
  def test_the_replacement_of_a_worker_can_be_interrupted
    error = Class.new(StandardError)
    slow = -> { rescued(error) { Timeout.timeout(0.05, error) { sleep 5 } } }
    driver = Driver.new([1, 2]) { |n| n == 1 ? Thread.exit : slow.call }
    run_pool(FastRspec::Runner::ThreadPool.new(1), driver, confirm: false)

    assert_equal({ 2 => error }, driver.results)
  end

  def test_driver_callbacks_are_not_inside_a_worker
    ids = []
    driver = Driver.new([:alone, 1, 2]) { |n| n }
    %i[finished result].each { |name| driver.define_singleton_method(name) { |*| (ids << FastRspec::Runner.worker_id) && nil } }
    run_pool(FastRspec::Runner::ThreadPool.new(2), driver)

    # This test may itself run in a worker.
    assert_equal [FastRspec::Runner.worker_id], ids.uniq
    assert_operator ids.size, :>=, 4
  end

  def test_threads_started_by_a_unit_belong_to_its_worker
    ids = -> { [FastRspec::Runner.worker_id, Thread.new { Thread.new { FastRspec::Runner.worker_id }.value }.value] }
    driver = run_pool(FastRspec::Runner::ThreadPool.new(3), Driver.new((1..9).to_a) { ids.call })

    assert_equal [1], driver.results.values.map { |pair| pair.uniq.size }.uniq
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

  # A SIGTERM is raised in the calling thread, and is not for the unit that happens to run there.
  def test_a_sigterm_ends_the_run_even_if_it_comes_during_an_exclusive_unit
    driver = Driver.new([:alone, 1]) { |unit| unit == :alone ? raise(SignalException, 'TERM') : unit }
    error = assert_raised(SignalException) { run_pool(FastRspec::Runner::ThreadPool.new(2), driver) }

    assert_equal ['SIGTERM', { 1 => 1 }, {}], [error.message, driver.results, driver.crashes]
  end

  def test_exclusive_units_run_in_serial_order
    driver = Driver.new(%i[a b c]) { |unit| unit }
    driver.define_singleton_method(:exclusive?) { |_unit| true }
    driver.define_singleton_method(:weight) { |unit| unit == :b ? 9 : 1 }

    assert_equal %i[a b c], run_pool(FastRspec::Runner::ThreadPool.new(2), driver).results.keys
  end

  # So that a suite which takes less than that stays serial from then on.
  def test_the_log_learns_how_long_it_takes_to_get_ready_for_threads
    log = FastRspec::Runner::RuntimeLog.new(nil)
    driver = Driver.new([1, 2]) { |n| n }
    scheduler = FastRspec::Runner::Scheduler.new(driver, log)
    FastRspec::Autoloads.stub(:settle!, -> { sleep 0.2 }) { FastRspec::Runner::ThreadPool.new(2).run(driver, scheduler) }
    scheduler.save

    assert_includes 0.2..5.0, FastRspec::Runner::Scheduler.new(driver, log).setup
  end

  # As with most Minitest suites: only a class that says `parallelize_me!` shares the process.
  def test_does_not_get_ready_for_threads_that_have_nothing_to_do
    FastRspec::Autoloads.stub(:settle!, -> { flunk }) do
      assert_equal({ alone: 1 }, run_pool(FastRspec::Runner::ThreadPool.new(2), Driver.new([:alone]) { 1 }).results)
    end
  end

  # Neither blocked units nor a blocking shutdown may keep the run, or a thread, alive.
  def test_a_second_interrupt_stops_threads_at_once
    [1, :alone].each do |unit|
      driver = Driver.new([unit]) { sleep 30 }
      driver.define_singleton_method(:shutdown) { sleep 30 }
      interrupted_twice(FastRspec::Runner::ThreadPool.new(2), driver)

      assert_equal({}, driver.crashes)
    end
  end

  def test_an_interrupt_survives_threads_that_raise_while_being_killed
    driver = Driver.new([1, 2]) do
      sleep 30
    ensure
      raise 'cleanup failed'
    end
    interrupted_twice(FastRspec::Runner::ThreadPool.new(2), driver)
  end

  # The callback's error starts the wind-down; the sibling is still busy when Ctrl-C arrives.
  def test_an_interrupt_during_the_wind_down_still_stops_the_threads
    blocked = Thread::Queue.new
    driver = Driver.new([1, 2]) { |n| n == 1 ? blocked.pop : (blocked << n) && sleep(30) }
    driver.define_singleton_method(:result) { |*| raise 'reporter bug' }
    interrupted_twice(FastRspec::Runner::ThreadPool.new(2), driver)
  end

  def test_an_interrupt_reaches_a_blocked_callback
    driver = Driver.new([1, 2]) { |n| n }
    driver.define_singleton_method(:result) { |*| sleep 30 }

    interrupted_twice(FastRspec::Runner::ThreadPool.new(2), driver)
  end

  def test_helper_threads_of_an_exclusive_unit_belong_to_its_worker
    driver = Driver.new([:alone]) { Thread.new { FastRspec::Runner.worker_id }.value }

    assert_equal({ alone: 0 }, run_pool(FastRspec::Runner::ThreadPool.new(2), driver).results)
  end

  private

  # Has a thread raise this in the main one, and returns once it has.
  def stray(error)
    thread = Thread.new do
      Thread.current.report_on_exception = false
      Thread.current.abort_on_exception = true
      raise error, 'stray'
    end
    sleep 0.001 while thread.alive?
    sleep 0.05 # on JRuby it arrives after that
    true
  end

  # The class of what the block raises, if it is this.
  def rescued(error)
    yield && :nothing
  rescue error => e
    e.class
  end
end
