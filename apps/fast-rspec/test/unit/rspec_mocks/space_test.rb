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
    def echo(*args, **options, &block) = [args, options, block&.call]
  end

  class AlarmClock < Clock; end
  WALL_CLOCK = Clock.new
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

  def test_pool_workers_replace_methods_of_the_same_instance_one_after_the_other
    overlapping { |value| allow(WALL_CLOCK).to receive(:tick).and_return(value) }

    assert_equal :real, WALL_CLOCK.tick
    assert_empty WALL_CLOCK.singleton_methods
  end

  def test_what_one_worker_replaces_other_workers_do_not_see
    while_a_worker_has_replaced_methods do
      assert_equal %i[real real real], pool_thread { clock_answers }.value
      assert_equal [[2], { a: 3 }, 4], pool_thread { AlarmClock.new.echo(2, a: 3) { 4 } }.value
      assert_equal [NoMethodError] * 2, pool_thread { errors_of_missing_methods }.value
    end
  end

  # A server that `before(:suite)` has started, say.
  def test_threads_of_no_worker_see_what_is_replaced
    while_a_worker_has_replaced_methods { assert_equal [1, 1, 1], clock_answers }
  end

  def test_an_instance_that_got_a_message_for_any_instance_is_still_the_only_one_for_its_worker
    finish = Queue.new
    busy = held_worker(finish) do
      expect_any_instance_of(Clock).to receive(:tick).and_return(1)
      Clock.new.tick
    end

    assert_equal :real, pool_thread { Clock.new.tick }.value
    finish << true

    assert_nil busy.value
  end

  # Each has one object and wants the other's.
  def test_pool_workers_that_wait_for_each_other
    clocks = Array.new(2) { Clock.new }
    both = Queue.new
    workers = [clocks, clocks.reverse].map { |mine, others| pool_thread { replace_in_turn(mine, others, both) } }
    outcomes = workers.map { |worker| worker.join(20)&.value }

    assert_equal 1, outcomes.count(nil)
    assert_includes outcomes.compact.first, 'each waits for the other'
    assert_equal %i[real real], clocks.map(&:tick)
  end

  # One of the two gets the claim for their example, and the other has it then.
  def test_threads_of_one_example_that_wait_at_the_same_time
    finish = Queue.new
    busy = held_worker(finish) { allow(Clock).to receive(:now) }
    outcomes = nil
    waiting = pool_thread do
      failure do
        threads = [Thread.new { stub_const("#{RSpecMocksSpaceTest}::SETTING", 2) },
                   Thread.new { allow(Clock).to receive_messages(now: 3) }]
        outcomes = [*threads.map(&:value), Clock.now]
      end
    end
    sleep 0.05
    finish << true
    [busy, waiting].each(&:value)

    assert_equal [[2, { now: 3 }, 3], :real, :real], [outcomes, SETTING, Clock.now]
  end

  class Ghost
    def self.method_missing(name, *) = name == :missing ? self : super
    def self.respond_to_missing?(*) = false
  end

  class Poltergeist < Ghost; end

  def test_a_missing_method_that_another_worker_has_replaced_is_missing_for_who_was_called
    finish = Queue.new
    busy = held_worker(finish) { allow(Ghost).to receive(:missing).and_return(1) }

    assert_equal [Ghost, Poltergeist], pool_thread { [Ghost.missing, Poltergeist.missing] }.value
  ensure
    finish << true
    busy.join
  end

  # The other has replaced the inherited method before this one does so for all instances.
  def test_any_instance_reaches_an_object_that_another_worker_has_stubbed
    finish = Queue.new
    busy = held_worker(finish) { allow(WALL_CLOCK).to receive(:tick).and_return(1) }
    answer = nil
    outcome = pool_thread do
      failure do
        expect_any_instance_of(Clock).to receive(:tick).and_return(2)
        Thread.new { finish << true }
        answer = WALL_CLOCK.tick
      end
    end.value

    assert_equal [nil, 2, nil, :real], [outcome, answer, busy.value, WALL_CLOCK.tick]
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

  # Not every framework cleans up in an `ensure`: Minitest runs no teardown after `Thread.exit`.
  def test_what_a_worker_that_is_gone_has_replaced_comes_back
    gone = pool_thread { [RSpec::Mocks.setup, replace_everything] }
    gone.join

    assert_equal [1, 2, 3], [Clock.now, WALL_CLOCK.tick, SETTING]
    assert pool_thread { failure { nil } }.join(20)
    assert_equal %i[real real real], [Clock.now, WALL_CLOCK.tick, SETTING]
  end

  def test_a_worker_that_is_gone_holds_nobody_up
    dying = Queue.new
    gone = pool_thread { [RSpec::Mocks.setup, replace_everything, dying.pop] }
    sleep 0.001 until dying.num_waiting == 1
    waiting = pool_thread { failure { allow(Clock).to receive(:now) } }
    sleep 0.001 until waiting.stop?
    gone.kill

    assert waiting.join(20)
    assert_equal :real, Clock.now
  end

  private

  def while_a_worker_has_replaced_methods
    finish = Queue.new
    worker = held_worker(finish) do
      allow(Clock).to receive_messages(now: 1, missing: 1)
      allow(WALL_CLOCK).to receive(:tick).and_return(1)
      allow_any_instance_of(Clock).to receive(:echo).and_return(1)
      allow_any_instance_of(Clock).to receive(:missing).and_return(1)
    end
    yield
  ensure
    finish << true
    worker.join
  end

  def replace_in_turn(mine, others, both)
    failure do
      allow(mine).to receive(:tick)
      both << true
      sleep 0.001 until both.size == 2
      allow(others).to receive(:tick)
    end
  rescue ThreadError => e
    e.message
  end

  def replace_everything
    RSpec::Mocks.allow_message(Clock, :now) { 1 }
    RSpec::Mocks.allow_message(WALL_CLOCK, :tick) { 2 }
    RSpec::Mocks::ConstantMutator.stub("#{RSpecMocksSpaceTest}::SETTING", 3)
  end

  def clock_answers = [Clock.now, AlarmClock.now, WALL_CLOCK.tick]

  def errors_of_missing_methods
    [Clock, Clock.new].map do |object|
      object.missing
    rescue NoMethodError => e
      e.class
    end
  end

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
