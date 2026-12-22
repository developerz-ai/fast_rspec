# frozen_string_literal: true

require 'json'
require 'fast_rspec/batteries/faker'
require_relative '../../oracles/faker/golden'

class FakerGoldenTest < Minitest::Test
  def test_every_generator_returns_upstreams_values_for_the_same_seed
    skip unless RUBY_ENGINE == 'ruby' # the digests hold CRuby's random stream

    expected = JSON.parse(File.read(FakerGolden::FILE))
    actual = FakerGolden.digests
    differing = (expected.keys | actual.keys).reject { |name| expected[name] == actual[name] }

    assert_equal [], differing
  end
end
