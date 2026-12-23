# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/support/object_formatter'

# As upstream: a hash that compares by identity is shown as an ordinary one.
class RSpecObjectFormatterTest < Minitest::Test
  class Unhashable
    def hash = raise('no hash')
    def inspect = 'unhashable'
  end

  def test_equal_keys_are_shown_once
    hash = {}.compare_by_identity
    2.times { |value| hash[+'a'] = value }

    assert_equal({ 'a' => 1 }.inspect, format(hash))
  end

  def test_a_key_that_refuses_to_be_one_raises
    hash = {}.compare_by_identity
    hash[Unhashable.new] = 1

    assert_equal('no hash', assert_raises(RuntimeError) { format(hash) }.message)
    assert_equal '[unhashable]', format([Unhashable.new])
  end

  private

  def format(object) = RSpec::Support::ObjectFormatter.format(object)
end
