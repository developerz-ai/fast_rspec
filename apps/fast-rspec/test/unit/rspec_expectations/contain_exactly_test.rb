# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require 'fast_rspec/rspec/expectations'

RSpec::Expectations.configuration.syntax = :expect

class RSpecContainExactlyTest < Minitest::Test
  include RSpec::Matchers

  def test_order_does_not_matter_but_counts_do
    results = [[2, 1, 2], [1, 1, 2], [1, 2, 2, 2]].map { |actual| contain_exactly(1, 2, 2).matches?(actual) }

    assert_equal [true, false, false], results
  end

  # The equal 1 must not be spent on the expected 1, as nothing else is an Integer.
  def test_equal_elements_may_have_to_be_left_to_a_matcher
    assert contain_exactly(1, be_an(Integer)).matches?([1, 1.0])
  end

  def test_matchers_are_paired_with_what_the_others_leave
    assert contain_exactly(be_an(Object), start_with('a'), eq('ab')).matches?(['ab', 'ac', 3])
    assert mismatch(contain_exactly(eq('ab'), eq('ab')), %w[ab ac])
  end

  def test_elements_with_a_broken_hash_or_equality
    broken = Class.new { def hash = raise('no hash') }.new

    assert contain_exactly(broken, 1).matches?([1, broken])
    assert mismatch(contain_exactly(Float::NAN), [Float::NAN])
  end

  def test_message
    matcher = contain_exactly(1, nil, 'b')
    matcher.matches?([1, 'c', 'd'])

    assert_equal <<~MESSAGE, matcher.failure_message
      expected collection contained:  [1, nil, "b"]
      actual collection contained:    [1, "c", "d"]
      the missing elements were:      [nil, "b"]
      the extra elements were:        ["c", "d"]
    MESSAGE
  end

  def test_a_collection_that_declines_conversion_does_not_match
    declining = Object.new
    def declining.to_ary = nil

    assert mismatch(contain_exactly(1), declining)
  end

  # Trying every pairing would take practically forever.
  def test_large_ambiguous_collections
    numbers = (1..300).to_a
    matchers = numbers.map { |number| be >= number }

    assert contain_exactly(*matchers).matches?(numbers.shuffle(random: Random.new(1)))
    assert mismatch(contain_exactly(*matchers), [0, *numbers.drop(1)])
  end

  # As FuzzyMatcher compares: numbers by value, wherever they are.
  def test_elements_that_match_though_they_are_not_eql
    assert contain_exactly({ a: 1.0 }, [:b, [2]], 3).matches?([3.0, [:b, [2.0]], { a: 1 }])
    assert contain_exactly({ a: 1, b: 2 }).matches?([{ b: 2.0, a: 1 }])
    assert contain_exactly([/a/, String]).matches?([%w[cat text]])
  end

  def test_elements_that_contain_themselves
    list = [1]
    list << list

    assert contain_exactly(list, 2).matches?([2, list])
  end

  # Comparing each with each would be 160,000 comparisons.
  def test_large_plain_collections_of_which_one_element_differs
    row = ->(id) { { 'id' => id, 'tags' => ['a', id.to_s] } }
    matcher = contain_exactly(*(1..400).map(&row))
    message = nil

    assert_operator comparisons { message = matcher.matches?((2..401).map(&row)) || matcher.failure_message }, :<, 4000
    assert_includes message, "the missing elements were:      [#{row[1].inspect}]\n"
    assert_includes message, "the extra elements were:        [#{row[401].inspect}]\n"
  end

  # Each has to move on by one for the last to find a place.
  def test_a_pairing_that_moves_ten_thousand_others
    last = 10_000
    actuals_for = (0...last).to_h { |index| [index, [index, index + 1]] }.merge(last => [0])
    expecteds_for = actuals_for.each_with_object(Hash.new { |all, key| all[key] = [] }) do |(expected, actuals), all|
      actuals.each { |actual| all[actual] << expected }
    end
    maximizer = RSpec::Matchers::BuiltIn::ContainExactly::PairingsMaximizer.new(actuals_for, expecteds_for)
    solution = maximizer.find_best_solution

    assert_equal 0, solution.unmatched_item_count
    assert_predicate solution, :candidate?
  end

  private

  def mismatch(matcher, actual) = !matcher.matches?(actual)

  def comparisons(&)
    count = 0
    compare = RSpec::Support::FuzzyMatcher.method(:values_match?).unbind.bind(RSpec::Support::FuzzyMatcher)
    RSpec::Support::FuzzyMatcher.stub(:values_match?, ->(*pair) { (count += 1) && compare.call(*pair) }, &)
    count
  end
end
