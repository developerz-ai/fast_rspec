# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/method_signature_verifier'

class RSpecMethodSignatureTest < Minitest::Test
  class Subject
    def positional(one, two = 2) = [one, two]
    def keywords(one, two:, three: 3) = [one, two, three]
    def splat(one, *rest) = [one, rest]
  end

  def test_arity
    assert_equal [nil, nil], [error(:positional, 1), error(:positional, 1, 2)]
    assert_equal 'Wrong number of arguments. Expected 1 to 2, got 3.', error(:positional, 1, 2, 3)
    assert_equal 'Wrong number of arguments. Expected 1 or more, got 0.', error(:splat)
  end

  def test_keywords
    assert_nil error(:keywords, 1, two: 2)
    assert_equal 'Missing required keyword arguments: two', error(:keywords, 1, three: 3)
    assert_equal 'Invalid keyword arguments provided: four', error(:keywords, 1, two: 2, four: 4)
  end

  private

  ruby2_keywords def error(name, *args)
    signature = RSpec::Support::MethodSignature.new(Subject.instance_method(name))
    verifier = RSpec::Support::StrictSignatureVerifier.new(signature, args)
    verifier.valid? ? nil : verifier.error_message
  end
end
