# frozen_string_literal: true

require 'test_helper'
require 'webmock'
require 'fast_rspec/rspec/mocks'

# What a test starts belongs to the worker thread that runs the test, fibers too.
class WorkerGroupTest < Minitest::Test
  Group = FastRspec::WorkerGroup

  WAYS = {
    'a thread' => ->(work) { Thread.new(&work).value },
    'a fiber' => ->(work) { Fiber.new(&work).resume },
    'an external enumerator' => ->(work) { Enumerator.new { |results| results << work.call }.next },
    'a thread of a fiber' => ->(work) { Fiber.new { Thread.new(&work).value }.resume },
    'a fiber of a thread' => ->(work) { Thread.new { Fiber.new(&work).resume }.value }
  }.freeze

  def test_whatever_a_worker_starts_is_in_its_group
    in_worker do |group|
      WAYS.each { |name, start| assert_same group, start.call(-> { Group.current }), name }
    end
  end

  def test_workers_have_different_groups_and_leave_the_others_alone
    outer = Group.current
    first, second = Array.new(2) { in_worker(&:itself) }

    refute_same first, second
    assert_same outer, Group.current
  end

  def test_a_shared_thread_can_work_for_one_worker_after_the_other
    others = in_worker(&:itself)
    seen = in_worker do |own|
      WAYS.each { |name, start| Group.within(others) { assert_same others, start.call(-> { Group.current }), name } }
      assert_raises(IOError) { Group.within(others) { raise IOError } }
      [own, Group.current, Thread.current.group, Fiber.new { Group.current }.resume]
    end

    assert_equal 1, seen.uniq.size
  end

  def test_fibers_know_the_worker_and_see_its_stubs
    in_worker do |group|
      group.instance_variable_set(:@fast_rspec_worker_id, 7)
      WebMock::Scope.isolate!
      WebMock.stub_request(:get, 'http://a.test')
      WAYS.each do |name, start|
        seen = start.call(-> { [FastRspec::Runner.worker_id, WebMock::StubRegistry.instance.request_stubs.size] })

        assert_equal [7, 1], seen, name
      end
    ensure
      WebMock::Scope.release!
    end
  end

  def test_a_fiber_can_stub_for_its_example
    subject = Object.new
    in_worker do
      RSpec::Mocks.with_temporary_scope do
        Fiber.new { RSpec::Mocks.allow_message(subject, :answer) { 42 } }.resume

        assert_equal 42, subject.answer
      end
    end
  end

  private

  def in_worker = Thread.new { yield Group.enter }.value
end
