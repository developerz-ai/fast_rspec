# frozen_string_literal: true

require 'test_helper'

# What workers write down for the parent, which cleans up after those that are killed.
class IsolationBelongingsTest < Minitest::Test
  def setup
    skip 'only forked workers are killed one at a time' unless Process.respond_to?(:fork)

    @belongings = FastRspec::Isolation::Belongings.new('its things stay')
  end

  def test_each_worker_has_its_own
    add(3, 'a', { b: 1 })
    add(4, 'c')
    add(3, 'd')

    assert_equal([[[['a', { b: 1 }], ['d']], ''], [[['c']], '']], [take(3), take(4)])
  end

  # A pipe holds 64 KB. The parent reads it when a worker is lost, and there is room again.
  def test_what_there_is_no_room_for_is_said_when_the_worker_is_lost
    add(3, 'first')
    1000.times { |number| add(4, "/app/tmp/storage/fast_rspec-0123456789ab/#{number}") }
    other = take(3)
    taken, said = take(4)
    add(4, 'later')

    assert_equal([[[['first']], ''], [[['later']], '']], [other, take(4)])
    assert_operator(taken.size, :<, 1000)
    assert_equal("\nfast_rspec: worker 4 died, and not all it used had been noted: its things stay\n", said)
  end

  def test_what_cannot_be_written_down_is_said_too
    add(3, Mutex.new)
    add(4, 'x' * 5000)

    [3, 4].each do |worker|
      taken, said = take(worker)

      assert_empty(taken)
      assert_match(/worker #{worker} died/, said)
    end
  end

  private

  def add(worker, *belonging)
    Thread.new do
      FastRspec::Runner.enter_worker(worker, thread: true)
      @belongings.add(*belonging)
    end.join
  end

  # With what the parent says.
  def take(worker)
    taken = nil
    _, said = capture_io { taken = @belongings.take(worker) }
    [taken, said]
  end
end
