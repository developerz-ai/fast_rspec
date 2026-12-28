# frozen_string_literal: true

require_relative 'support/pools'

# What comes before the first unit of a worker, how many of them start, and when each gets the next one.
class HiringTest < Minitest::Test
  include PoolFixtures

  # The hooks have to know what the run is worth to spend no more than that on it.
  def test_the_hooks_hear_what_they_may_take
    skip unless FORK

    heard = [nil, 3.0].map do |seconds|
      given = nil
      FastRspec::Runner::Hooks.on(:before_fork, :pool_test) { |*args| given = args }
      run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2, 3, 4]) { |n| n }, seconds: seconds)
      given
    ensure
      FastRspec::Runner::Hooks.off(:before_fork, :pool_test)
    end

    share = FastRspec::Runner::ForkPool::SHARE

    assert_equal [[2, 2 * FastRspec::Runner::ForkPool::GUESS * share], [2, 6.0 * share]], heard
  end

  # C extensions that keep the address of an object do not survive that it moves: liquid-c, for one.
  def test_the_heap_is_collected_but_nothing_moves
    skip unless FORK

    before = GC.stat.values_at(:major_gc_count, :compact_count)
    run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2, 3, 4]) { |n| n }, seconds: 60)
    after = GC.stat.values_at(:major_gc_count, :compact_count)

    assert_operator after.first, :>, before.first
    assert_equal before.last, after.last
  end

  def test_a_cheap_run_gets_one_worker_and_a_long_one_all
    skip unless FORK

    pool = -> { FastRspec::Runner::ForkPool.new(4, all: false) }

    assert_equal(1, forks { run_pool(pool.call, Driver.new((1..50).to_a) { |n| n }, seconds: 0.0001) })
    assert_equal(4, forks { run_pool(pool.call, Driver.new((1..8).to_a) { |n| n }, seconds: 1.0) })
    # Nothing is known of these, until they turn out to take their time.
    assert_operator(forks { run_pool(pool.call, Driver.new((1..12).to_a) { sleep 0.2 }) }, :>, 2)
  end

  # With a large app each fork takes a while, and by the second one the first may have said that it can run nothing.
  def test_a_worker_that_is_unfit_at_once_costs_no_other
    skip unless FORK

    driver = Driver.new((1..8).to_a) { sleep(0.1) && Process.pid }
    driver.define_singleton_method(:boot) { |id| id.zero? ? raise(FastRspec::Runner::Unfit.new('no', nil)) : super(id) }
    said = with_slow_forks { capture_io { run_pool(FastRspec::Runner::ForkPool.new(4), driver) }.last }

    assert_equal [8, 3], [driver.results.size, shares(driver).size]
    assert_match(/no/, said)
  end

  # The one that runs what failed last time, the last unit, can do nothing else after that.
  def test_a_worker_that_has_come_too_far_is_replaced
    skip unless FORK

    driver = Driver.new((1..16).to_a) { |n| sleep(n == 16 ? 0.01 : 0.2) && Process.pid }
    count = forks { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.2, failed: [16]) }

    assert_equal [3, [16]], [count, shares(driver).find { |share| share.include?(16) }]
    shares(driver).each { |share| assert_equal share.sort, share }
  end

  # A failure has sent everybody home, to be confirmed, but for one that still boots.
  def test_a_worker_that_is_unfit_during_a_pause_does_not_end_the_run
    skip unless FORK

    with_attempts do |attempt|
      driver = Driver.new((1..8).to_a) { |n| sleep(0.05) && n == 1 && attempt.call == 1 ? :failed : n }
      driver.define_singleton_method(:fail_fast?) { true }
      driver.define_singleton_method(:boot) do |id|
        id == 1 ? sleep(0.6) && raise(FastRspec::Runner::Unfit.new('no', nil)) : super(id)
      end
      capture_io { run_pool(FastRspec::Runner::ForkPool.new(2), driver) }

      assert_equal 8, driver.results.size
    end
  end

  # By the runtime log the last unit takes as long as all others, so it goes first, and its worker rests. The other can
  # still take what is left.
  def test_a_worker_that_rests_is_not_replaced_while_others_run
    skip unless FORK

    driver = cleaning_up((1..16).to_a) { |n| sleep(n == 16 ? 0.01 : 0.1) && Process.pid }
    count = forks { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: ->(n) { n == 16 ? 2 : 0.1 }) }

    assert_equal [2, 16, [16]], [count, driver.results.size, shares(driver).min_by(&:size)]
  end

  # The other one dies, and there is no process to be had for a third: only once the one that rests has gone.
  def test_a_worker_that_rests_makes_room_if_nobody_else_can_go_on
    skip unless FORK

    driver = cleaning_up([1, 2, 3, 4]) { |n| n == 1 ? sleep(0.3) && exit!(1) : n }
    times = ->(n) { n == 4 ? 2 : 0.3 }
    said = with_no_room_for_fork(3) do
      Timeout.timeout(20) { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: times, confirm: false) }
    end

    assert_equal [[2, 3, 4], [1]], [driver.results.keys.sort, driver.crashes.keys]
    assert_match(/no room for more than 1 worker/, said)
  end

  # Worker 0 dies, and its database cannot be set up a second time. That of worker 1, which rests, can.
  def test_an_id_that_could_not_be_set_up_is_not_used_again
    skip unless FORK

    with_attempts do |boot|
      driver = cleaning_up([1, 2, 3, 4]) { |n| n == 1 ? exit!(1) : FastRspec::Runner.worker_id }
      driver.define_singleton_method(:boot) do |id|
        raise FastRspec::Runner::Unfit.new('is not empty', nil) if id.zero? && sleep(0.3) && boot.call > 1

        super(id)
      end
      times = ->(n) { n == 4 ? 2 : 0.3 }
      capture_io { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: times, confirm: false) }

      assert_equal({ 2 => 1, 3 => 1, 4 => 1 }, driver.results)
    end
  end

  def test_nobody_cleans_up_before_the_last_unit_and_the_first_does_so_alone
    skip unless FORK

    Tempfile.create('log') do |log|
      say = ->(text) { File.write(log.path, "#{text}\n", mode: 'a') }
      driver = cleaning_up((1..9).to_a) { |n| sleep(n == 1 ? 0.6 : 0.01) && say.call('unit') }
      driver.define_singleton_method(:shutdown) { say.call('starts') && sleep(0.1) && say.call('ends') && nil }
      run_pool(FastRspec::Runner::ForkPool.new(3), driver)

      assert_equal [*%w[unit] * 9, 'starts', 'ends', 'starts'], File.readlines(log.path, chomp: true).first(12)
      assert_equal 3, driver.farewells.size
    end
  end

  # Even if the units would be done before it is ready.
  def test_the_last_worker_is_replaced_if_units_are_left
    skip unless FORK

    slow = Class.new(Driver) { def boot(id) = sleep(0.3) && super }
    driver = slow.new([1, 2, 3, 4]) { |n| n == 4 ? exit!(1) : n }
    run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.03, failed: [3, 4])

    assert_equal [[1, 2, 3], [4]], [driver.results.keys.sort, driver.crashes.keys]
  end

  # Next time it is known what has to be saved for workers to be worth it.
  def test_the_log_learns_how_long_it_takes_to_start_workers
    skip unless FORK

    log = FastRspec::Runner::RuntimeLog.new(nil)
    driver = Driver.new([1, 2]) { |n| n }
    driver.define_singleton_method(:boot) { |id| super(id) && sleep(0.2) }
    scheduler = FastRspec::Runner::Scheduler.new(driver, log)
    FastRspec::Runner::ForkPool.new(2).run(driver, scheduler)
    scheduler.save

    assert_includes 0.2..5.0, FastRspec::Runner::Scheduler.new(driver, log).setup
  end

  # A busy machine takes longer, and later runs would not start any workers for that.
  def test_a_start_that_had_to_wait_for_a_cpu_was_no_longer_for_that
    skip unless FORK

    driver = Driver.new([1, 2]) { |n| n }
    driver.define_singleton_method(:boot) { |id| super(id) && sleep(0.2) }
    log = FastRspec::Runner::RuntimeLog.new(nil)
    scheduler = FastRspec::Runner::Scheduler.new(driver, log)
    watch = FastRspec::Runner::Stopwatch.new
    waited = 0
    watch.define_singleton_method(:waiting) { waited += 60 }
    FastRspec::Runner::Stopwatch.stub(:new, watch) { FastRspec::Runner::ForkPool.new(2).run(driver, scheduler) }
    scheduler.save

    assert_equal 0.0, log[FastRspec::Runner::Ledger::SETUP].seconds # rubocop:disable Minitest/AssertInDelta -- to the bit
  end

  # A formatter may take a while, and the worker has nothing to wait for.
  def test_a_worker_goes_on_while_its_result_is_reported
    skip unless FORK

    began, says_so = IO.pipe
    in_time = nil
    driver = Driver.new([1, 2]) { |n| n == 2 ? says_so.write('.') : n }
    driver.define_singleton_method(:result) do |unit, *rest|
      in_time = !began.wait_readable(10).nil? if unit == 1
      super(unit, *rest)
    end
    run_pool(FastRspec::Runner::ForkPool.new(1), driver)

    assert in_time
  end

  # Until the last of them has been forked, the first could have run several units.
  def test_a_worker_that_is_ready_begins_before_the_last_is_started
    skip unless FORK

    began, says_so = IO.pipe
    in_time = nil
    pool = FastRspec::Runner::ForkPool.new(3)
    pool.define_singleton_method(:start) do |id, driver|
      in_time = !began.wait_readable(10).nil? if id == 2
      super(id, driver).tap { |_pid, wire| wire.io.wait_readable(10) } # it is ready
    end
    run_pool(pool, Driver.new([1, 2, 3]) { says_so.write('.') })

    assert in_time
  end

  def test_as_many_workers_as_there_is_room_for
    skip unless FORK

    pool = FastRspec::Runner::ForkPool.new(4)
    pool.define_singleton_method(:start) { |id, driver| id < 2 ? super(id, driver) : raise(Errno::EMFILE) }
    driver = Driver.new((1..20).to_a) { |n| n }
    _out, err = capture_io { run_pool(pool, driver) }

    assert_equal 20, driver.results.size
    assert_equal 1, err.scan('no room for more than 2 workers').size
  end

  private

  # What is said meanwhile.
  def with_no_room_for_fork(number, &)
    forks = 0
    FastRspec::Runner::Hooks.on(:each_fork, :pool_test) { raise Errno::EAGAIN if (forks += 1) == number }
    capture_io(&).last
  ensure
    FastRspec::Runner::Hooks.off(:each_fork, :pool_test)
  end

  def with_slow_forks
    FastRspec::Runner::Hooks.on(:each_fork, :pool_test) { sleep 0.2 }
    yield
  ensure
    FastRspec::Runner::Hooks.off(:each_fork, :pool_test)
  end
end
