# frozen_string_literal: true

require 'test_helper'
require 'timeout'

class WorkQueueTest < Minitest::Test
  # What the queue asks of the scheduler; `costs` are seconds.
  Plan = Struct.new(:costs) do
    def cost(index) = costs[index]
    def seconds(index) = costs[index]
    def tests(_index) = 1
  end

  def queue(costs, workers: 2, urgent: [])
    FastRspec::Runner::WorkQueue.new(Plan.new(costs), [*costs.each_index], workers, urgent: urgent)
  end

  # What one worker gets, with or without others that could take what it leaves behind.
  def rounds(queue, others: true)
    last = -1
    taken = []
    while (index = queue.next_after(last) { others })
      queue.take(index)
      taken << last = index
    end
    taken
  end

  def test_units_go_out_in_serial_order
    assert_equal [0, 1, 2, 3], rounds(queue([1, 1, 1, 1]))
  end

  # Two workers need 3.5 s for all of it, and so does the unit alone.
  def test_a_unit_that_would_hold_up_the_end_is_brought_forward
    held_up = queue([1, 1, 1, 3.5, 0.5])

    assert_equal [3, 4], rounds(held_up)
    assert_equal [0, 1, 2], rounds(held_up)
  end

  def test_what_is_urgent_is_brought_forward
    assert_equal [2, 3], rounds(queue([1, 1, 1, 1], urgent: [2]))
  end

  def test_nothing_is_brought_forward_if_nobody_could_run_the_others
    assert_equal [0, 1, 2, 3], rounds(queue([1, 1, 1, 9], urgent: [2]), others: false)
  end

  # What nobody could measure does not hold up anything.
  def test_units_that_take_no_time_stay_where_they_are
    assert_equal [0, 1, 2, 3], rounds(queue([0.0, 0.0, 0.0, 0.0]))
    assert_equal [2, 3], rounds(queue([0.0, 0.0, 1.0, 0.0]))
  end

  # Looking through all of them for each takes minutes.
  def test_a_large_suite
    all = [*0...50_000]
    Timeout.timeout(20) do
      [[0.0, []], [0.001, all], [0.001, all.last(25_000)]].each do |cost, urgent|
        queue = queue(all.map { cost }, workers: 8, urgent: urgent)
        rounds(queue) until queue.empty?

        assert_equal 0, queue.tests
      end
    end
  end

  def test_what_comes_back_goes_where_it_was_and_a_retry_to_a_new_worker
    queue = queue([1, 1, 1, 1])
    4.times { |index| queue.take(index) }
    queue.put_back([1, 3])
    queue.retry(2)

    assert_equal [3, 3.0, 3], [queue.size, queue.seconds(0), queue.next_after(1) { true }]
    assert_equal [[2, 3], [1]], [rounds(queue), rounds(queue)]
    assert_empty queue
  end
end
