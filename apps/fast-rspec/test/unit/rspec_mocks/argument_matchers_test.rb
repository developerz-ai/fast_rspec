# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/mocks'

class RSpecArgumentMatchersTest < Minitest::Test
  include RSpec::Mocks::ArgumentMatchers

  # As Hashie::Dash, whose `to_h` has all keys that were declared, and takes no notice of a block.
  class Declared < Hash
    def to_h = { city: nil }.merge(self)
  end

  def test_a_hash_with_a_to_h_of_its_own_is_described_by_what_is_in_it
    declared = Declared.new.merge!(type: anything)

    assert_equal 'hash_including(type: "anything")', hash_including(declared).description.sub(':type=>', 'type: ')
    assert_operator hash_including(declared), :===, { type: 1, size: 2 }
  end

  # A spec may go on filling the hash that it has given.
  def test_the_hash_given_is_the_one_that_counts
    expected = { a: 1 }
    matcher = hash_including(expected)
    expected[:b] = 2

    refute_operator matcher, :===, { a: 1 }
    assert_operator matcher, :===, { a: 1, b: 2 }
  end
end
