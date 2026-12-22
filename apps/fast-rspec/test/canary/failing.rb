# frozen_string_literal: true

require_relative '../test_helper'

# Must be reported as one failure, one error and one pass. See the Rakefile.
class CanaryTest < Minitest::Test
  def test_fails = assert_equal(1, 2)
  def test_raises = raise('canary')
  def test_passes = assert_equal(1, 1)
end
