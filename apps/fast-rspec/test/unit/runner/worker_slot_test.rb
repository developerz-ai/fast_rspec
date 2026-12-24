# frozen_string_literal: true

require_relative 'support/pools'

# Suites that wait for all child processes themselves, as process managers do: they get to know how a worker ended,
# and we do not. The handler may be there from the helper on.
class WorkerSlotTest < Minitest::Test
  include PoolFixtures

  HANDLERS = ['IGNORE', proc do
    sleep 0.001 while Process.wait(-1, Process::WNOHANG)
  rescue Errno::ECHILD
    nil
  end].freeze

  def setup
    skip 'no forked workers here' unless FORK
    @lost = []
    FastRspec::Runner::Hooks.on(:worker_lost, :test) { |id| @lost << id }
  end

  def teardown = FastRspec::Runner::Hooks.off(:worker_lost, :test)

  def test_workers_that_somebody_else_has_waited_for
    HANDLERS.each do |handler|
      driver = with_handler(handler) { fork_run([1, 2, 3]) { |n| n } }

      assert_equal [{ 1 => 1, 2 => 2, 3 => 3 }, {}, []], [driver.results.sort.to_h, driver.crashes, @lost]
    end
  end

  def test_a_worker_that_dies_is_noticed_all_the_same
    HANDLERS.each do |handler|
      driver = with_handler(handler) { fork_run([1, 2, 3]) { |n| n == 2 ? exit!(9) : n } }

      assert_equal [1, 3], driver.results.keys.sort
      assert_match(/worker \d died/, driver.crashes.fetch(2))
    end
    assert_equal 4, @lost.size # the unit has run twice each time
  end

  # The system does so when memory runs out. What a test has forked goes on, and holds the socket open.
  def test_a_worker_that_is_killed_in_the_middle_of_a_message
    pool = FastRspec::Runner::ForkPool.new(2)
    socket = nil
    pool.define_singleton_method(:child_main) { |id, driver, own| super(id, driver, socket = own) }
    held_open, gone = IO.pipe
    driver = with_attempts do |attempt|
      units = Driver.new([1, 2]) do |n|
        die_talking(socket, held_open, gone) if n == 1 && attempt.call == 1
        n
      end
      Timeout.timeout(60) { run_pool(pool, units) }
    end

    assert_equal [{ 1 => 1, 2 => 2 }, 1], [driver.results.sort.to_h, @lost.size]
  ensure
    gone&.close
  end

  # Here the last thing that the worker says makes the difference.
  def test_a_worker_that_does_not_get_through_its_exit_handlers
    HANDLERS.each do |handler|
      with_handler(handler) { fork_run([1, 2]) { |n| at_exit { exit!(true) } && nil if n == 1 } }
    end

    assert_equal 2, @lost.size
  end

  private

  # The forked process ends when the test does.
  def die_talking(socket, held_open, gone)
    fork do
      gone.close
      held_open.read
      exit!(true)
    end
    socket.write([1000].pack('Q>'), 'the beginning')
    Process.kill('KILL', Process.pid) && sleep
  end

  def with_handler(handler)
    previous = trap('CLD', handler)
    yield
  ensure
    trap('CLD', previous || 'DEFAULT')
  end
end
