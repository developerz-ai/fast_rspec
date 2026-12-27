# frozen_string_literal: true

require_relative 'support/pools'

# Workers that end before their work is done.
class WorkerDeathsTest < Minitest::Test
  include PoolFixtures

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

  ENDS = {
    -> { Process.kill(:KILL, Process.pid) && sleep } => /SIGKILL.*\), perhaps killed .* for want of memory\z/,
    -> { exit!(true) } => /exit 0\)\z/,
    -> { exit!(FastRspec::Runner::Worker::DISCONNECTED) } => /\), as a test closed its connection .*\z/
  }.freeze

  def test_a_crash_counts_at_once_where_nothing_runs_again
    skip unless FORK

    ENDS.each do |crash, reason|
      with_attempts do |attempt|
        driver = fork_run([1, 2, 3], confirm: false) { |n| n == 2 && attempt.call == 1 ? crash.call : n }

        assert_equal({ 1 => 1, 3 => 3 }, driver.results.sort.to_h)
        assert_match(/\Aworker \d died \(.*#{reason}/, driver.crashes.fetch(2))
      end
    end
  end

  # The orphan inherits the worker's socket, so its death never shows as end-of-file, while the
  # other worker keeps the parent busy until the crash has been reported.
  def test_a_dead_worker_is_noticed_while_its_child_holds_the_socket
    skip unless FORK

    driver = Driver.new([2, *3..5000]) do |n|
      next sleep(0.01) unless n == 2

      fork { sleep 20 }
      exit!(3)
    end
    driver.define_singleton_method(:result) { |*| crashes.any? ? :stop : nil }
    Timeout.timeout(20) { run_pool(FastRspec::Runner::ForkPool.new(2), driver, confirm: false) }

    assert_equal [2], driver.crashes.keys
  end

  def test_a_worker_that_dies_shutting_down_fails_the_run
    skip unless FORK

    driver = Driver.new([1, 2]) { |n| n }
    def driver.shutdown = exit!(4)
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)

    assert_includes driver.crashes.fetch(nil), 'while shutting down'
  end

  # Workers are given several short units at a time. What a dead one had not begun runs elsewhere, once.
  def test_units_waiting_in_a_worker_that_dies_are_not_lost
    skip unless FORK

    with_attempts do |attempt|
      driver = Driver.new((1..40).to_a) { |n| n == 7 ? exit!(9) : attempt.call && n }
      run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.0001)

      assert_equal (1..40).to_a - [7], driver.results.keys.sort
      assert_equal [7], driver.crashes.keys
      assert_equal 39, attempt.call - 1
    end
  end

  def test_the_reason_of_a_death_says_what_to_look_for
    skip unless FORK

    driver = fork_run([:killed, :closed, 1]) do |unit|
      case unit
      when :killed then Process.kill(:KILL, Process.pid)
      when :closed then ObjectSpace.each_object(UNIXSocket) { |socket| socket.close unless socket.closed? }
      end
    end

    assert_equal [1], driver.results.keys
    assert_includes driver.crashes.fetch(:killed), 'want of memory'
    assert_includes driver.crashes.fetch(:closed), 'closed its connection'
  end
end
