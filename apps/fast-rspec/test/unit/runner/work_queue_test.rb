# frozen_string_literal: true

require 'test_helper'
require 'timeout'

class WorkQueueTest < Minitest::Test
  # What the queue asks of the scheduler; `costs` are seconds.
  Plan = Struct.new(:costs, :setup) do
    def cost(index) = costs[index]
    def seconds(index) = costs[index]
    def tests(_index) = 1
  end

  def queue(costs, workers: 2, urgent: [], setup: 0.0)
    FastRspec::Runner::WorkQueue.new(Plan.new(costs, setup), [*costs.each_index], workers, urgent: urgent)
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

  # It may take longer than expected. One that takes 3 s would be in time when 3 s are left for each of two workers.
  # It goes when 4.5 s are, or less if it takes long to start a worker for what this one leaves behind.
  def test_a_long_unit_has_a_head_start_where_workers_start_quickly
    costs = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 3.0]

    assert_equal([[0, 7], [0, 1, 2, 7], [0, 1, 2, 3, 7]],
                 [0.0, 1.0, 2.0].map { |setup| rounds(queue(costs, setup: setup)) })
  end

  # With 7 s left for two workers the first unit has to start now. A worker that has run the second cannot take it,
  # and the short ones would keep it from ending. What starts in its place can.
  def test_a_worker_makes_way_for_a_long_unit_that_it_has_passed
    costs = [4.0, 1.0, 1.0, 1.0, 1.0]
    in_time, too_dear, not_yet = [[costs, 0.0], [costs, 1.0], [[*costs, 9.0], 0.0]].map do |all, setup|
      queue(all, setup: setup).tap { |queue| queue.take(1) }
    end

    assert_nil in_time.next_after(1) { true }
    assert_equal 0, in_time.next_after(-1) { true }
    assert_equal([2, 5], [too_dear, not_yet].map { |queue| queue.next_after(1) { true } })
  end

  # Or in a suite of many small units they would all start early at the end, each with a new worker after it.
  def test_a_unit_that_is_short_next_to_the_whole_has_none
    assert_equal [*0..96, 99], rounds(queue(Array.new(100) { |n| n == 99 ? 2 : 1 }))
  end

  # The same in every run, however many take equally long.
  def test_of_units_that_take_as_long_the_first_goes_first
    queue = queue(Array.new(200) { |n| n.odd? ? 0.004 : 0.002 }, workers: 200)
    taken = Array.new(200) { queue.next_after(-1) { true }.tap { |index| queue.take(index) } }

    assert_equal [*0...200].partition(&:odd?).flatten, taken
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
