# frozen_string_literal: true

require_relative 'support/pools'
require 'socket'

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

    events, driver = replacement_run(deferred: false)
    old = driver.results.fetch(16)
    replacement = replacement_of(events, old)

    assert_operator events.index(['shutdown', *old]), :<, events.index(['boot', *replacement])
    shares(driver).each { |share| assert_equal share.sort, share }
  end

  def test_a_replaced_worker_parks_before_its_slot_is_reused_and_shuts_down_after_the_last_unit
    skip unless FORK

    events, driver = replacement_run(deferred: true)
    old = driver.results.fetch(16)
    replacement = replacement_of(events, old)

    assert_operator events.index(['park', *old]), :<, events.index(['boot', *replacement])
    last_unit = events.rindex { |event| event.first == 'unit' }

    assert_operator last_unit, :<, events.index(['shutdown', *old])
    assert_equal [old, replacement].sort, driver.farewells.select { |id, _pid| id == old.first }.sort
  end

  def test_deferred_generations_have_distinct_environment_numbers
    skip unless FORK

    driver = Driver.new([1, :alone]) { ENV.fetch('TEST_ENV_NUMBER') }
    driver.define_singleton_method(:defer_fork_shutdown?) { true }
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)

    assert_equal 2, driver.results.values.uniq.size
  end

  def test_deferred_confirmations_do_not_exhaust_processes
    skip unless FORK

    driver = Driver.new((1..30).to_a) { :failed }
    driver.define_singleton_method(:defer_fork_shutdown?) { true }
    pool = FastRspec::Runner::ForkPool.new(2)
    _out, error = capture_io { run_pool(pool, driver) }

    refute_includes error, 'deferred suite teardown holds'
    assert_equal(5, driver.units.count { |unit| pool.verdicts.confirmed?(unit) })
    assert_equal 30, driver.results.size
  end

  def test_parent_eof_grants_parked_worker_cleanup
    parent, child = UNIXSocket.pair
    wire = FastRspec::Runner::Wire.new(child)
    parent.close

    assert_predicate wire, :shutdown_granted?
  ensure
    parent&.close unless parent.closed?
    child&.close
  end

  def test_shutdown_grant_drains_buffered_assignments_but_not_the_next_word
    parent, child = UNIXSocket.pair
    wire = FastRspec::Runner::Wire.new(child)
    words = FastRspec::Runner::Wire
    parent.write(".#{[1, words::LEAVE, words::STOP, words::SHUTDOWN, 2].pack('N*')}")
    child.read(1) # Leave assignments in the IO buffer, not only in the socket.

    assert_predicate wire, :shutdown_granted?
    assert wire.told_to_leave?(0)
    assert_equal 2, child.read(4).unpack1('N')
  ensure
    parent&.close
    child&.close
  end

  def test_parent_eof_mid_word_grants_parked_worker_cleanup
    parent, child = UNIXSocket.pair
    wire = FastRspec::Runner::Wire.new(child)
    parent.write([1].pack('N*').byteslice(0, 2))
    parent.close

    assert_predicate wire, :shutdown_granted?
  ensure
    parent&.close unless parent.closed?
    child&.close
  end

  def test_impact_recording_does_not_defer_single_unit_teardown
    require 'fast_rspec/impact'

    driver = Driver.new([]) { nil }
    driver.define_singleton_method(:defer_fork_shutdown?) { true }
    recording = FastRspec::Impact::Pool::Driver.new(driver, nil)

    refute_predicate recording, :defer_fork_shutdown?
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
    pool.define_singleton_method(:start) do |id, driver, **options|
      in_time = !began.wait_readable(10).nil? if id == 2
      super(id, driver, **options).tap { |_pid, wire| wire.io.wait_readable(10) } # it is ready
    end
    run_pool(pool, Driver.new([1, 2, 3]) { says_so.write('.') })

    assert in_time
  end

  def test_as_many_workers_as_there_is_room_for
    skip unless FORK

    pool = FastRspec::Runner::ForkPool.new(4)
    pool.define_singleton_method(:start) { |id, driver, **options| id < 2 ? super(id, driver, **options) : raise(Errno::EMFILE) }
    driver = Driver.new((1..20).to_a) { |n| n }
    _out, err = capture_io { run_pool(pool, driver) }

    assert_equal 20, driver.results.size
    assert_equal 1, err.scan('no room for more than 2 workers').size
  end

  private

  def replacement_run(deferred:)
    hooks = FastRspec::Runner::Hooks
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'events')
      mark = lambda do |event, id|
        File.open(file, 'a') { |io| io.syswrite("#{event} #{id} #{Process.pid}\n") }
        [id, Process.pid]
      end
      hooks.on(:worker_park, :hiring) { |id| mark.call('park', id) } if deferred
      driver = replacement_driver(file, mark, deferred)
      Timeout.timeout(10) { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.2, failed: [16]) }
      [replacement_events(file), driver]
    end
  ensure
    hooks.off(:worker_park, :hiring) if deferred
  end

  def replacement_events(file)
    File.readlines(file).map do |line|
      event, id, pid = line.split
      [event, id.to_i, pid.to_i]
    end
  end

  def replacement_driver(file, mark, deferred)
    driver = Driver.new((1..16).to_a) do |n|
      # Keep the other initial worker occupied until the replacement has booted.
      Timeout.timeout(5) { sleep 0.01 until File.readlines(file).grep(/^boot /).size >= 3 } if n == 1
      mark.call('unit', FastRspec::Runner.worker_id)
    end
    driver.define_singleton_method(:defer_fork_shutdown?) { deferred }
    driver.define_singleton_method(:boot) { |id| super(id) && mark.call('boot', id) }
    driver.define_singleton_method(:shutdown) { mark.call('shutdown', FastRspec::Runner.worker_id) }
    driver
  end

  def replacement_of(events, old)
    boots = events.select { |event| event.first == 'boot' }

    assert_equal 3, boots.size

    _, id, pid = boots.last

    assert_equal old.first, id
    refute_equal old.last, pid
    [id, pid]
  end

  def with_slow_forks
    FastRspec::Runner::Hooks.on(:each_fork, :pool_test) { sleep 0.2 }
    yield
  ensure
    FastRspec::Runner::Hooks.off(:each_fork, :pool_test)
  end
end
