# frozen_string_literal: true

require 'test_helper'

# Every pool must deliver the same results as a serial run; only the process pools can lose one.
class PoolTest < Bootstrap::Test
  class Driver
    attr_reader :units, :results, :crashes, :farewells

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
    def boot(_id) = nil
    def call(unit) = @work.call(unit)
    def shutdown = FastRspec::Runner.worker_id
    def finished(payload, _worker) = @farewells << payload

    def result(unit, payload, _worker)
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

  def test_stop_ends_dispatch
    pools.each do |pool|
      driver = run_pool(pool, Driver.new((1..500).to_a) { |n| n == 1 ? :stop : sleep(0.001) })

      assert_operator driver.results.size, :<, 100, "#{pool.class} ran #{driver.results.size} units after :stop"
    end
  end

  def test_exclusive_units_run_alone_under_threads
    running = Thread::Queue.new
    driver = Driver.new([:alone, *1..20]) do |unit|
      running << unit
      sleep 0.002
      seen = running.size
      running.pop
      seen if unit == :alone
    end
    run_pool(FastRspec::Runner::ThreadPool.new(4), driver)

    assert_equal 1, driver.results[:alone]
  end

  def test_crashed_unit_is_retried_once_then_reported
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2, 3]) { |n| n == 2 ? exit!(9) : n })

    assert_equal({ 1 => 1, 3 => 3 }, driver.results.sort.to_h)
    assert_equal [2], driver.crashes.keys
    assert_includes driver.crashes[2], 'exit 9'
  end

  def test_unmarshalable_payload_is_reported_not_swallowed
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { |n| n == 1 ? proc {} : n })

    assert_includes driver.crashes.fetch(1), 'could not be sent'
  end

  def test_boot_failure_raises_in_the_parent
    skip unless FORK

    driver = Driver.new([1, 2]) { |n| n }
    def driver.boot(_id) = raise('no database')
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)
    raise 'expected BootError'
  rescue FastRspec::Runner::BootError => e
    assert_includes e.message, 'no database'
  end

  def test_workers_get_parallel_tests_env_numbers
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new((1..40).to_a) do
      sleep 0.002
      ENV.fetch('TEST_ENV_NUMBER')
    end)

    assert_equal ['', '2'], driver.results.values.uniq.sort
  end
end
