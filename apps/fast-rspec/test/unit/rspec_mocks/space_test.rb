# frozen_string_literal: true

require_relative 'support'

class RSpecMocksSpaceTest < Minitest::Test
  include RSpecMocksSupport

  def test_unusable_outside_of_an_example
    error = begin
      RSpec::Mocks.allow_message(Object.new, :x)
    rescue RSpec::Mocks::OutsideOfExampleError => e
      e
    end

    assert_includes error.message, 'outside of the per-test lifecycle'
  end

  def test_nested_scopes_see_and_keep_the_outer_doubles
    assert_passes do
      outer = double(value: 1)
      RSpec::Mocks.with_temporary_scope { allow(outer).to receive(:other).and_return(2) }
      raise 'lost' unless outer.value == 1
    end
  end

  def test_scope_opened_before_the_outer_one_was_used
    RSpec::Mocks.with_temporary_scope do
      RSpec::Mocks.with_temporary_scope { RSpec::Mocks.allow_message(Object.new, :x) }

      assert_predicate RSpec::Mocks.space.proxies, :empty?
    end
  end

  def test_extra_teardown_is_harmless
    RSpec::Mocks.teardown
    assert_passes { double }
  end

  def test_an_example_without_mocks_allocates_nothing
    skip unless RUBY_ENGINE == 'ruby'
    cycle = lambda do
      RSpec::Mocks.setup
      RSpec::Mocks.verify
      RSpec::Mocks.teardown
    end
    cycle.call
    before = GC.stat(:total_allocated_objects)
    100.times { cycle.call }

    assert_operator GC.stat(:total_allocated_objects) - before, :<, 10
  end

  def test_threads_of_an_example_see_its_stubs
    subject = Object.new
    seen = nil
    assert_passes do
      expect(subject).to receive(:answer).exactly(4).times.and_return(42)
      seen = Array.new(4) { Thread.new { subject.answer } }.map(&:value)
    end
    assert_equal [42] * 4, seen
  end

  # Each worker verifies and resets only what its own examples mocked: the first to start may
  # finish while the other is still inside its example.
  def test_pool_workers_do_not_share_a_space
    finish_busy = Queue.new
    finish_idle = Queue.new
    busy = held_worker(finish_busy) { expect(double('busy')).to receive(:never_called) }
    idle = held_worker(finish_idle) { Thread.new { double(ok: 1).ok }.join }
    finish_busy << true

    assert_includes busy.value, '(Double "busy").never_called'
    finish_idle << true

    assert_nil idle.value
  end

  class Clock
    def self.now = :real
    def tick = :real
  end
  SETTING = :real

  # Overlapping, they would put back each other's replacements.
  def test_pool_workers_replace_what_they_share_one_after_the_other
    overlapping { |value| allow(Clock).to receive(:now).and_return(value) }
    overlapping { |value| allow_any_instance_of(Clock).to receive(:tick).and_return(value) }
    overlapping { |value| stub_const("#{RSpecMocksSpaceTest}::SETTING", value) }

    assert_equal %i[real real real], [Clock.now, Clock.new.tick, SETTING]
  end

  def test_pool_workers_replace_methods_of_env_one_after_the_other
    overlapping { |value| allow(ENV).to receive(:fetch).and_return(value) }

    assert_equal ENV.to_h['PATH'], ENV.fetch('PATH', nil)
  end

  def test_pool_workers_do_not_wait_for_each_other_over_objects_of_their_own
    finish = Queue.new
    busy = held_worker(finish) { allow(Clock).to receive(:now) }
    other = held_worker(Queue.new << true) do
      allow(Clock.new).to receive(:tick)
      class_double(Clock, now: 1).now
    end

    assert_nil other.value
    finish << true

    assert_nil busy.value
  end

  # `Thread#kill` runs no `after` hooks here, as the example never gets to its end.
  def test_a_worker_that_is_gone_holds_nobody_up
    pool_thread do
      RSpec::Mocks.setup
      RSpec::Mocks.allow_message(Clock, :hour) { 1 }
    end.join

    assert pool_thread { failure { allow(Clock).to receive(:minute) } }.join(20)
  ensure
    Clock.singleton_class.remove_method(:hour)
  end

  private

  # Two workers do the same; the second starts within the first one's example and ends after it.
  def overlapping(&example)
    finish_first = Queue.new
    finish_second = Queue.new
    entered = Queue.new
    first = held_worker(finish_first) { instance_exec(:first, &example) }
    second = pool_thread do
      failure do
        instance_exec(:second, &example)
        entered << true
        finish_second.pop
      end
    end

    assert_nil entered.pop(timeout: 0.1)
    finish_first << true
    [first.value, entered.pop, finish_second << true, second.value]
  end

  def pool_thread
    Thread.new do
      FastRspec::WorkerGroup.enter
      yield
    end
  end

  # Runs an example as the thread pool does, in a thread group of its own, and keeps the
  # example open until `finish` is pushed.
  def held_worker(finish, &example)
    started = Queue.new
    thread = Thread.new do
      FastRspec::WorkerGroup.enter
      failure do
        instance_exec(&example)
        started << true
        finish.pop
      end
    end
    started.pop
    thread
  end
end
