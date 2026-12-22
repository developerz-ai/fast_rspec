# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# Expected orders come from rspec-core 3.13.6: the same seed has to reproduce the same run.
class RSpecCoreOrderingTest < Minitest::Test
  include RSpecCore::Command

  SPEC = <<~RUBY
    RSpec.describe('g') { 6.times { |i| it("e\#{i}") {} } }
    RSpec.describe('h', order: :defined) { 3.times { |i| it("d\#{i}") {} } }
    RSpec.describe('i') { 2.times { |i| describe("n\#{i}") { 3.times { |j| it("x\#{i}\#{j}") {} } } } }
  RUBY

  ORDERS = {
    1 => %w[e0 e5 e2 e1 e4 e3 d0 d1 d2 x01 x02 x00 x12 x11 x10],
    42 => %w[x12 x10 x11 x02 x01 x00 e5 e1 e0 e3 e4 e2 d0 d1 d2],
    65_535 => %w[x12 x11 x10 x00 x01 x02 d0 d1 d2 e4 e5 e0 e3 e1 e2]
  }.freeze

  def test_seed_gives_the_order_of_rspec
    ORDERS.each do |seed, names|
      assert_equal names, order('--seed', seed.to_s)
    end
  end

  def test_defined_order_is_the_default
    assert_equal %w[e0 e1 e2 e3 e4 e5 d0 d1 d2 x00 x01 x02 x10 x11 x12], order
  end

  private

  def order(*)
    run_spec(SPEC, '-fd', *).out.scan(/^ +([edx]\d+)$/).flatten
  end
end
