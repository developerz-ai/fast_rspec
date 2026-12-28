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

  # As where a database server has no connection left. The suite has done nothing that its driver could report.
  def test_a_run_whose_workers_all_find_no_room_says_why
    skip unless FORK

    driver = Driver.new([1, 2, 3]) { |n| n }
    driver.define_singleton_method(:boot) { |_id| raise FastRspec::Runner::Unfit.new('The server is full.', nil) }
    error = assert_raised(FastRspec::Runner::BootError) { run_pool(FastRspec::Runner::ForkPool.new(2), driver) }

    assert_equal('no worker could be started. The server is full.', error.message)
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

  # What a worker throws to leave is not for tests to catch, nor the other way round.
  def test_a_unit_that_throws_what_nobody_catches
    skip unless FORK

    driver = fork_run([1, 2]) do |n|
      n == 1 ? throw(:leave) : n
    rescue UncaughtThrowError => e
      e.tag
    end

    assert_equal({ 1 => :leave, 2 => 2 }, driver.results)
  end

  def test_a_second_interrupt_stops_at_once
    skip unless FORK

    interrupted_twice(FastRspec::Runner::ForkPool.new(2), Driver.new([1, 2]) { sleep 30 })
  end

  def test_each_fork_hook_runs_for_replacements_too
    skip unless FORK

    assert_equal(3, forks { run_with_one_crash })
  end

  def test_a_copy_of_a_worker_that_a_test_leaves_behind_keeps_quiet
    skip unless FORK

    driver = fork_run((1..6).to_a) { |n| [n, (fork if n.odd?)].first }

    assert_equal (1..6).to_h { |n| [n, n] }, driver.results.sort.to_h
    assert_empty driver.crashes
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

  def with_stdin(io)
    original = $stdin.dup
    $stdin.reopen(io)
    yield
  ensure
    $stdin.reopen(original)
  end
end
