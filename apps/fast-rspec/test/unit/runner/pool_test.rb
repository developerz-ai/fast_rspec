# frozen_string_literal: true

require_relative 'support/pools'

# Every pool must deliver the same results as a serial run.
class PoolTest < Minitest::Test
  include PoolFixtures

  # A teardown may still use the database that was set up before it.
  def test_exit_hooks_run_in_reverse
    hooks = FastRspec::Runner::Hooks
    order = []
    %i[first second].each { |name| hooks.on(:worker_exit, name) { order << name } }
    hooks.run(:worker_exit, 0)

    assert_equal %i[second first], order & %i[first second]
  ensure
    %i[first second].each { |name| hooks.off(:worker_exit, name) }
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

  def test_a_unit_raising_epipe_is_reported_once_not_retried
    pools.drop(1).each do |pool|
      with_attempts do |attempt|
        driver = run_pool(pool, Driver.new([1, 2]) { |n| n == 2 ? attempt.call && raise(Errno::EPIPE) : n })

        assert_includes driver.crashes.fetch(2), 'EPIPE'
        assert_equal 1, attempt.call - 1
      end
    end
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
end
