# frozen_string_literal: true

require 'open3'
require_relative 'support/pools'

# Every pool must deliver the same results as a serial run.
class PoolTest < Minitest::Test
  include PoolFixtures

  # A teardown may still use the database that was set up before it. In a process of its own, as in this
  # one there are hooks that the run of this very test needs.
  def test_exit_hooks_run_in_reverse
    lib = File.expand_path('../../../lib', __dir__)
    out, = Open3.capture2e(RbConfig.ruby, "-I#{lib}", '-rfast_rspec', '-e', <<~RUBY)
      hooks = FastRspec::Runner::Hooks
      %w[first second].each { |name| hooks.on(:worker_exit, name) { puts name } }
      hooks.run(:worker_exit, 0)
    RUBY

    assert_equal "second\nfirst\n", out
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
  # Whatever a unit leaves behind, a serial run has it too for the units after it, and not for
  # those before it. The longest are the last here, one of which must not be kept for the end.
  def test_no_worker_runs_a_unit_before_an_earlier_one
    skip unless FORK

    seconds = [*[0.04] * 12, 0.08, 0.3]
    driver = Driver.new([*seconds.each_index]) { |unit| sleep(seconds[unit]) && Process.pid }
    run_pool(FastRspec::Runner::ForkPool.new(3), driver, seconds: ->(unit) { seconds[unit] })

    assert_equal driver.units, driver.results.keys.sort
    shares(driver).each { |share| assert_equal share.sort, share }
  end

  # They are all in one process, and see what the long one did wherever it ran.
  def test_threads_keep_a_long_unit_in_its_place_unless_the_order_is_random
    seconds = [*[0.02] * 9, 0.3]
    { false => 8..9, true => 0..1 }.each do |random, places|
      started = Thread::Queue.new
      driver = Driver.new([*seconds.each_index]) { |unit| started << unit and sleep(seconds[unit]) }
      driver.define_singleton_method(:random_order?) { random }
      run_pool(FastRspec::Runner::ThreadPool.new(2), driver, seconds: ->(unit) { seconds[unit] })

      assert_includes places, Array.new(10) { started.pop }.index(9)
    end
  end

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
        driver = Driver.new([1, 2]) { |n| n == 2 ? attempt.call && raise(Errno::EPIPE) : n }
        run_pool(pool, driver, confirm: false)

        assert_includes driver.crashes.fetch(2), 'EPIPE'
        assert_equal 1, attempt.call - 1
      end
    end
  end

  # Some projects raise on every warning, which would end the run.
  def test_what_the_runner_says_is_no_warning
    code = "def Warning.warn(*, **) = raise('a warning'); FastRspec::Runner.say('hello')"
    lib = File.expand_path('../../../lib', __dir__)

    assert_equal ['', "fast_rspec: hello\n"],
                 Open3.capture3(RbConfig.ruby, '-W0', "-I#{lib}", '-rfast_rspec', '-e', code).first(2)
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
