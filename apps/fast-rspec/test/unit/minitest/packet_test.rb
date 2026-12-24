# frozen_string_literal: true

require 'test_helper'
require 'minitest'
require 'fast_rspec/minitest/pool/packet'

class MinitestPacketTest < Minitest::Test
  Packet = FastRspec::MinitestPool::Packet

  # Something a plugin may put on a result.
  module Marked
    def marked? = true
  end

  def result(name, seconds = 0.1 + 0.2)
    Minitest::Result.new(name).tap do |result|
      result.klass = 'SomeTest'
      result.assertions = 3
      result.time = seconds
      result.source_location = ['test/some_test.rb', name.size]
    end
  end

  def round_trip(results, names = results.map(&:name), unannounced = [])
    Packet.load(Packet.dump(results, unannounced, names), names)
  end

  # All that a reporter can see, and in the same order.
  def state(result)
    result.instance_variables.map { |name| [name, result.instance_variable_get(name)] }
  end

  def test_what_passed_arrives_as_it_was
    results = %w[test_b test_a test_ünï].map { |name| result(name) }
    [results.map(&:name), %w[other names]].each do |names|
      arrived, unannounced = round_trip(results, names, [1])

      assert_equal(results.map { |one| state(one) }, arrived.map { |one| state(one) })
      assert_equal Set[1], unannounced
    end
  end

  def test_nobody_can_change_the_names_that_the_parent_goes_by
    names = %w[test_a].freeze
    arrived, = round_trip([result('test_a')], names)
    arrived.first.name << '!'

    assert_equal %w[test_a], names
  end

  # A failure, something in `metadata`, a variable, a module and a clock that somebody has stubbed.
  ODD = [->(result) { result.failures << Minitest::Skip.new('later') }, ->(result) { result.metadata[:retries] = 2 },
         ->(result) { result.instance_variable_set(:@file, 'x') }, ->(result) { result.extend(Marked) },
         ->(result) { result.time = 1 }].freeze

  def test_what_is_not_like_the_others_stays_in_its_place
    results = Array.new(7) { |n| result("test_#{n}") }
    ODD.each.with_index(1) { |change, index| change.call(results[index]) }
    arrived, = round_trip(results)

    assert_equal(results.map { |one| state(one) }, arrived.map { |one| state(one) })
    assert_equal([4], arrived.each_index.select { |index| arrived[index].respond_to?(:marked?) })
  end

  def test_a_unit_without_results
    assert_equal [[], Set[]], round_trip([])
    assert_equal [[], Set[]], round_trip([], %w[test_a])
  end

  def test_names_that_the_parent_knows_are_not_sent
    results = [result('test_a'), result('test_b')]

    refute_includes Packet.dump(results, [], %w[test_a test_b]), 'test_b'
    assert_includes Packet.dump(results, [], %w[test_b test_a]), 'test_b'
  end
end
