# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/expectations'

RSpec::Expectations.configuration.syntax = :expect

# Values that mean something of their own by a method that all have. What is asked of them has to be what
# upstream asks: another method, and a matcher may pass that has to fail.
class RSpecOddValuesTest < Minitest::Test
  include RSpec::Matchers

  # As Hashie::Dash, whose `to_h` has all keys that were declared, and takes no notice of a block.
  class Declared < Hash
    def to_h = { city: nil }.merge(self)
  end

  # Has nothing in it until somebody asks for the keys.
  class LazyHash < Hash
    def keys = merge!(name: 1).each_key.to_a
  end

  class LazyArray < Array
    def each(&) = replace([1, 2]) && super
    def size = replace([1, 2]) && super
  end

  # Holds what a database has sent, yields what it makes of that, and compares by it.
  class Converted < Array
    def each(&) = map(&:to_i).each(&)
    def map(&) = Array.new(size) { |index| yield self[index] }
    def ==(other) = to_enum(:each).to_a == other
  end

  # Of a result with many pages, this is one.
  class Page < Array
    def size = 40
  end

  class Uncounted < Hash
    def size = 0
  end

  # A condition in a query language: `==` and `!` make others of it.
  class Condition
    def ==(_other) = Condition.new
    def ! = Condition.new
  end

  def setup
    @declared = Declared.new.merge!(type: 1)
  end

  def test_attributes_expected_by_a_hash_with_a_to_h_of_its_own
    object = Struct.new(:type)

    assert_operator have_attributes(@declared), :matches?, object.new(1)
    refute_operator have_attributes(@declared), :matches?, object.new(2)
    assert_operator have_attributes(@declared), :does_not_match?, object.new(2)
  end

  def test_a_hash_with_a_to_h_of_its_own_stands_for_what_is_in_it
    value = { type: 0 }

    assert_operator match(@declared), :matches?, { type: 1 }
    assert_operator include(a: @declared), :matches?, { a: { type: 1 } }
    assert_operator change { value.dup }.to(@declared), :matches?, -> { value[:type] = 1 }
  end

  def test_a_hash_with_a_to_h_of_its_own_is_described_by_what_is_in_it
    assert_equal 'have attributes {type: 1}', have_attributes(@declared).description.sub(':type => 1', 'type: 1')
  end

  # A null object, or a stub.
  def test_a_value_that_calls_itself_everything_is_no_matcher
    value = Object.new
    def value.is_a?(_type) = true

    refute RSpec::Matchers.is_a_matcher?(value)
    assert_operator match([value]), :matches?, [value]
  end

  def test_a_collection_that_answers_nil_with_true
    value = Set[1, 2]
    def value.nil? = true

    assert_operator contain_exactly(2, 1), :matches?, value
  end

  def test_a_collection_that_loads_its_elements_when_they_are_asked_for
    assert_operator contain_exactly(2, 1), :matches?, LazyArray.new
    assert_operator include(a_kind_of(Symbol)), :matches?, LazyHash.new
    assert_equal '{name: 1}', RSpec::Support::ObjectFormatter.format(LazyHash.new).sub(':name=>1', 'name: 1')
  end

  def test_a_collection_that_yields_other_elements_than_it_holds
    assert_operator contain_exactly(2, 1), :matches?, Converted.new(%w[1 2])
    assert_operator contain_exactly(a_kind_of(Integer), 1), :matches?, Converted.new(%w[1 2])
    refute_operator contain_exactly(2, 3), :matches?, Converted.new(%w[1 2])
  end

  def test_a_collection_that_counts_more_than_it_holds
    page = Page.new([1, 2])

    assert_operator contain_exactly(2, 1), :matches?, page
    refute_operator contain_exactly(a_kind_of(Integer), 1), :matches?, page
  end

  # A list equals itself, but NaN does not.
  def test_an_element_that_holds_nan_matches_nothing
    row = [1, Float::NAN]

    refute_operator contain_exactly(row), :matches?, [row]
    refute_operator contain_exactly({ a: row }, 1), :matches?, [1, { a: row }]
    assert_operator contain_exactly([1, 2.0]), :matches?, [[1, 2]]
  end

  # What is expected is compared as a plain copy, what there is as it is.
  def test_an_element_with_methods_of_its_own
    text = +'one'
    def text.==(_other) = true

    assert_operator contain_exactly(text), :matches?, ['two']
    refute_operator contain_exactly(Uncounted[a: 1]), :matches?, [Uncounted[a: 1]]
    assert_operator contain_exactly(Uncounted[a: 1], a_kind_of(Integer)), :matches?, [1, { a: 1 }]
  end

  # `fetch` is what decides, not `key?`.
  def test_a_hash_that_finds_keys_its_own_way
    value = { 'a' => 1 }
    def value.fetch(key, ...) = super(key.to_s, ...)

    assert_operator match({ a: 1 }), :matches?, value
  end

  # `not_to` takes the opposite of what the matcher answers.
  def test_an_equality_that_answers_with_an_object
    assert_same true, start_with(Condition.new).matches?([1])
    assert_raises(RSpec::Expectations::ExpectationNotMetError) { expect([1]).not_to start_with(Condition.new) }
  end
end
