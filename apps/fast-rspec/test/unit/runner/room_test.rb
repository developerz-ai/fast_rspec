# frozen_string_literal: true

require_relative 'support/pools'
require 'fast_rspec/runner/room'

# On limits that the kernel really sets. It counts what the user has running anywhere, so of 1 nothing is left.
class RoomTest < Minitest::Test
  include PoolFixtures

  Room = FastRspec::Runner::Room

  def setup
    skip 'only Linux counts threads as processes' unless FORK && RUBY_PLATFORM.include?('linux')
    skip 'nothing limits root' if Process.uid.zero?
  end

  def test_what_there_is_room_for
    assert_equal([5, 0], [Room.count(5), limited_to(1) { Room.count(5) }])
    assert_nil Room.check
    assert_raises(Errno::EAGAIN) { limited_to(1) { Room.check } }
  end

  def test_nothing_is_left_of_the_attempt
    threads = Thread.list
    Room.count(3)

    assert_equal threads, Thread.list
  end

  # Ruby's `fork` itself would wait there until somebody makes room.
  def test_the_workers_there_are_do_the_work_of_those_for_which_there_is_no_room
    driver = Driver.new((1..20).to_a) { Process.pid }
    pool = FastRspec::Runner::ForkPool.new(4)
    limit = method(:limit)
    pool.define_singleton_method(:start) { |*args| super(*args).tap { limit.call(1) } }
    _out, err = capture_io { limited_to(nil) { Timeout.timeout(60) { run_pool(pool, driver) } } }

    assert_equal [20, 1], [driver.results.size, driver.results.values.uniq.size]
    assert_equal 1, err.scan('no room for more than 1 worker: ').size
  end

  # Upstream's tests would run there as well. What a worker takes is more than its process.
  def test_a_limit_decides_how_many_workers_there_are
    kinds = { 0 => [:serial, 1], 7 => [:serial, 1], 8 => [:fork, 2], 15 => [:fork, 3], 16 => [:fork, 4] }
    kinds.each do |tasks, kind|
      pool = nil
      _out, err = capture_io { limited_to(1) { Room.stub(:count, tasks) { pool = pool_for_four } } }

      assert_equal kind, [pool.kind, pool.size]
      assert_equal tasks == 16, err.empty?
    end
  end

  private

  def pool_for_four
    config = Struct.new(:workers, :pool, :every_worker) { def workers_forced? = true }.new(4, :fork)
    FastRspec::Runner.pool_for(Driver.new([1, 2, 3, 4]), nil, config)
  end

  def limit(count) = Process.setrlimit(:NPROC, count, Process.getrlimit(:NPROC).last)

  def limited_to(count)
    before = Process.getrlimit(:NPROC).first
    limit(count) if count
    yield
  ensure
    limit(before)
  end
end
