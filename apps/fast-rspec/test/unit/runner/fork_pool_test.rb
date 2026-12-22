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
  # other worker keeps the parent busy until the crash has been reported.
  def test_a_dead_worker_is_noticed_while_its_child_holds_the_socket
    skip unless FORK

    driver = Driver.new([2, *3..5000]) do |n|
      next sleep(0.01) unless n == 2

      fork { sleep 20 }
      exit!(3)
    end
    driver.define_singleton_method(:result) { |*| crashes.any? ? :stop : nil }
    Timeout.timeout(20) { run_pool(FastRspec::Runner::ForkPool.new(2), driver) }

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

  # `marshal_dump` runs after the unit did, so its failure must not run the unit again.
  def test_a_payload_that_fails_to_serialise_is_not_run_again
    skip unless FORK

    with_attempts do |attempt|
      driver = fork_run([1, 2]) { |n| n == 2 ? attempt.call && Undumpable.new : n }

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

  # The driver captures what units print; it no longer collects by the time the process exits.
  def test_what_exit_handlers_print_reaches_the_workers_own_output
    skip unless FORK

    Tempfile.create('out') do |out|
      pid = fork do
        $stdout.reopen(out.path, 'a')
        driver = Driver.new([1]) { at_exit { print 'at exit' } }
        driver.define_singleton_method(:boot) { |id| super(id).tap { $stdout.reopen(File::NULL) } }
        run_pool(FastRspec::Runner::ForkPool.new(1), driver)
        exit!(0)
      end
      Process.wait(pid)

      assert_equal 'at exit', File.read(out.path)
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

  def with_stdin(io)
    original = $stdin.dup
    $stdin.reopen(io)
    yield
  ensure
    $stdin.reopen(original)
  end
end
