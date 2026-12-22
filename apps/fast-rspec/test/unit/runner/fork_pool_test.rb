# frozen_string_literal: true

require 'pty' if Process.respond_to?(:fork)
require_relative 'support/pools'

# What only separate processes can do: die, lose a result, or be started again.
class ForkPoolTest < Minitest::Test
  include PoolFixtures

  class Unloadable
    def marshal_dump = 1
    def marshal_load(_) = require('no/such/file')
  end

  class Exiting < Unloadable
    def marshal_load(_) = exit
  end

  class Undumpable
    def marshal_dump = raise('cannot dump')
  end

  def test_crashed_unit_is_tried_twice_then_reported
    skip unless FORK

    [true, false].each do |confirm|
      with_attempts do |attempt|
        driver = fork_run([1, 2, 3], confirm: confirm) do |n|
          next n unless n == 2

          attempt.call
          exit!(9)
        end

        assert_equal({ 1 => 1, 3 => 3 }, driver.results.sort.to_h)
        assert_includes driver.crashes.fetch(2), 'exit 9'
        assert_equal 2, attempt.call - 1
      end
    end
  end

  def test_crashed_unit_that_succeeds_on_retry_is_a_result
    skip unless FORK

    [true, false].each do |confirm|
      driver = run_with_one_crash(confirm: confirm)

      assert_equal [{ 1 => 1, 2 => 2 }, {}], [driver.results.sort.to_h, driver.crashes]
    end
  end

  # What ours say is advice, and a backtrace would bury it. Anyone else's comes with one.
  def test_only_foreign_errors_while_booting_come_with_a_backtrace
    skip unless FORK

    messages = [FastRspec::Error, RuntimeError].map do |error|
      driver = Driver.new([1, 2]) { |n| n }
      driver.define_singleton_method(:boot) { |_id| raise error, 'no database' }
      assert_raised(FastRspec::Runner::BootError) { run_pool(FastRspec::Runner::ForkPool.new(2), driver) }.message
    end

    assert_match(/\Aworker \d failed to start: no database\z/, messages.first)
    assert_match(/: RuntimeError: no database\n.*#{File.basename(__FILE__)}:\d+/, messages.last)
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

  def test_a_second_interrupt_stops_at_once
    skip unless FORK

    interrupted_twice(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { sleep 30 })
  end

  def test_each_fork_hook_runs_for_replacements_too
    skip unless FORK

    assert_equal(3, forks { run_with_one_crash })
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

  def test_a_copy_of_a_worker_that_a_test_leaves_behind_keeps_quiet
    skip unless FORK

    driver = fork_run((1..6).to_a) { |n| [n, (fork if n.odd?)].first }

    assert_equal (1..6).to_h { |n| [n, n] }, driver.results.sort.to_h
    assert_empty driver.crashes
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

  def test_a_cheap_run_gets_one_worker_and_a_long_one_all
    skip unless FORK

    pool = -> { FastRspec::Runner::ForkPool.new(4, all: false) }

    assert_equal(1, forks { run_pool(pool.call, Driver.new((1..50).to_a) { |n| n }, seconds: 0.0001) })
    assert_equal(4, forks { run_pool(pool.call, Driver.new((1..8).to_a) { |n| n }, seconds: 1.0) })
    # Nothing is known of these, until they turn out to take their time.
    assert_operator(forks { run_pool(pool.call, Driver.new((1..12).to_a) { sleep 0.2 }) }, :>, 2)
  end

  # The one that runs what failed last time, the last unit, can do nothing else after that.
  def test_a_worker_that_has_come_too_far_is_replaced
    skip unless FORK

    driver = Driver.new((1..16).to_a) { |n| sleep(n == 16 ? 0.01 : 0.2) && Process.pid }
    count = forks { run_pool(FastRspec::Runner::ForkPool.new(2), driver, seconds: 0.2, failed: [16]) }

    assert_equal [3, [16]], [count, shares(driver).find { |share| share.include?(16) }]
    shares(driver).each { |share| assert_equal share.sort, share }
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
    FastRspec::Runner::ForkPool.new(2).run(driver, FastRspec::Runner::Scheduler.new(driver, log))

    assert_includes 0.2..5.0, FastRspec::Runner::Scheduler.new(driver, log).setup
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

  def test_unmarshalable_payload_is_reported_not_swallowed
    skip unless FORK

    driver = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { |n| n == 1 ? proc {} : n })

    assert_includes driver.crashes.fetch(1), 'could not be sent'
  end

  # `marshal_dump` runs after the unit did, which has not died.
  def test_a_payload_that_fails_to_serialise_is_not_taken_for_a_death
    skip unless FORK

    with_attempts do |attempt|
      driver = fork_run([1, 2], confirm: false) { |n| n == 2 ? attempt.call && Undumpable.new : n }

      assert_includes driver.crashes.fetch(2), 'cannot dump'
      assert_equal 1, attempt.call - 1
    end
  end

  def test_a_payload_of_a_class_only_the_worker_knows_loses_that_unit_only
    skip unless FORK

    driver = fork_run([1, 2, 3]) { |n| n == 2 ? Object.const_set(:WorkerOnly, Struct.new(:a)).new(1) : n }

    assert_includes driver.crashes.fetch(2), 'could not be read'
    assert_equal [1, 3], driver.results.keys.sort
  end

  def test_workers_do_not_wait_for_keyboard_input
    skip unless FORK

    PTY.open do |_keyboard, terminal|
      with_stdin(terminal) { assert_equal [nil], fork_run([1, 2]) { $stdin.gets }.results.values.uniq }
    end
  end

  def test_workers_keep_redirected_input
    skip unless FORK

    reader, writer = IO.pipe
    writer.puts 'fixture'
    writer.close

    with_stdin(reader) { assert_includes fork_run([1, 2]) { $stdin.gets }.results.values, "fixture\n" }
  end

  def test_a_payload_that_cannot_be_loaded_loses_that_unit_only
    skip unless FORK

    [Unloadable, Exiting].each do |payload|
      driver = fork_run([1, 2, 3]) { |n| n == 2 ? payload.new : n }

      assert_includes driver.crashes.fetch(2), 'could not be read'
      assert_equal [1, 3], driver.results.keys.sort
    end
  end

  # As in a serial run: what a test left for the end happens, once, in the process it ran in.
  def test_exit_handlers_of_tests_run_and_the_parents_do_not
    skip unless FORK

    Dir.mktmpdir do |dir|
      note = ->(name) { File.write(File.join(dir, name), '') }
      parent = Process.pid
      at_exit { note.call('parents') if Process.pid != parent && Dir.exist?(dir) }
      left = fork_run([1, 2]) { |n| at_exit { note.call("unit#{n}") } && Tempfile.new('left').path }

      assert_equal %w[unit1 unit2], Dir.children(dir).sort
      assert_empty(left.results.values.select { |path| File.exist?(path) })
    end
  end

  # It may have to quit a browser, say.
  def test_a_worker_that_takes_its_time_to_exit_holds_up_nobody
    skip unless FORK

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    seconds = {}
    driver = Driver.new([1, 2, 3]) { |n| (n == 1 ? at_exit { sleep 3 } : sleep(0.3)) && nil }
    driver.define_singleton_method(:result) do |unit, *|
      seconds[unit] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      nil
    end
    run_pool(FastRspec::Runner::ForkPool.new(3), driver)

    assert_equal [1, 2, 3], seconds.keys.sort
    assert_operator seconds.values.max, :<, 3
  end

  # The driver captures what units print; it no longer collects by the time the process exits.
  def test_what_exit_handlers_print_reaches_the_workers_own_output
    skip unless FORK

    Tempfile.create('out') do |out|
      pid = fork do
        $stdout.reopen(out.path, 'a')
        driver = Driver.new([1]) { at_exit { print 'at exit' } && nil }
        driver.define_singleton_method(:boot) { |id| super(id).tap { $stdout.reopen(File::NULL) } }
        run_pool(FastRspec::Runner::ForkPool.new(1), driver)
        exit!(0)
      end
      Process.wait(pid)

      assert_equal 'at exit', File.read(out.path)
    end
  end

  def test_exclusive_units_run_alone_after_the_others_in_serial_order
    skip unless FORK

    Dir.mktmpdir do |dir|
      driver = Driver.new([:a, :b, *1..4]) do
        Tempfile.create('running', dir) { sleep(0.05) && Dir.children(dir).size }
      end
      driver.define_singleton_method(:exclusive?) { |unit| unit.is_a?(Symbol) }
      driver.define_singleton_method(:weight) { |unit| unit == :b ? 9 : 1 }
      run_pool(FastRspec::Runner::ForkPool.new(3), driver)

      assert_equal [[:a, 1], [:b, 1]], driver.results.to_a.last(2)
    end
  end

  def test_exclusive_units_do_not_run_once_the_run_has_been_stopped
    skip unless FORK

    assert_equal [1], fork_run([:alone, 1]) { :stop }.results.keys
  end

  # Also the number of another worker, as the names of databases are only read once it has its own.
  def test_workers_get_parallel_tests_env_numbers
    skip unless FORK

    { '' => ['', '2'], '_sys' => %w[_sys _sys_2] }.each do |suffix, numbers|
      driver = FastRspec.configuration.stub(:env_suffix, suffix) do
        run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new((1..40).to_a) do
          sleep 0.002
          [ENV.fetch('TEST_ENV_NUMBER'), FastRspec::Runner::Worker.env_number(1)]
        end)
      end

      assert_equal numbers.product([numbers.last]), driver.results.values.uniq.sort
    end
  end

  private

  def forks
    count = 0
    FastRspec::Runner::Hooks.on(:each_fork, :test) { count += 1 }
    yield
    count
  ensure
    FastRspec::Runner::Hooks.off(:each_fork, :test)
  end

  def with_stdin(io)
    original = $stdin.dup
    $stdin.reopen(io)
    yield
  ensure
    $stdin.reopen(original)
  end
end
