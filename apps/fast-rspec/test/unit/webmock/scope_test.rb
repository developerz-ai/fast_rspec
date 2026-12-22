# frozen_string_literal: true

require_relative 'support'

class WebMockScopeTest < Minitest::Test
  include WebMockTestSupport

  def test_isolated_threads_have_their_own_stubs_and_history
    with_webmock do
      stub_request(:get, 'shared.com').to_return(body: 'shared')
      results = %w[a b].map { |name| isolated { answers_of(name) } }.map(&:value)

      assert_equal [%w[shared a a 2], %w[shared b b 2]], results
      assert_blocked { get('http://own.com') }
      assert_equal 0, WebMock::RequestRegistry.instance.times_executed(a_request(:get, 'shared.com'))
    end
  end

  def test_threads_that_are_not_isolated_share_them
    with_webmock do
      Thread.new { stub_request(:get, 'a.com').to_return(body: 'x') }.join

      assert_equal 'x', get('http://a.com').body
    end
  end

  private

  def isolated(&)
    Thread.new do
      WebMock::Scope.isolate!
      yield
    end
  end

  # The last one from a thread of the test's own, which belongs to the same test.
  def answers_of(name)
    stub_request(:get, 'own.com').to_return(body: name)
    bodies = [get('http://shared.com').body, get('http://own.com').body]
    bodies << Thread.new { get('http://own.com').body }.value
    bodies << WebMock::RequestRegistry.instance.times_executed(a_request(:get, 'own.com')).to_s
  end
end
