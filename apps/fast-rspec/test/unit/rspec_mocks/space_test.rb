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

  private

  # Runs an example as the thread pool does, in a thread group of its own, and keeps the
  # example open until `finish` is pushed.
  def held_worker(finish, &example)
    started = Queue.new
    thread = Thread.new do
      ThreadGroup.new.add(Thread.current)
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
