# frozen_string_literal: true

require 'open3'
require 'rbconfig'

class WebMockWiringTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)

  def test_what_may_go_out_stays_as_the_suite_has_it
    assert_equal 'true', run_wiring(<<~RUBY)
      require 'webmock'
      before = WebMock.net_connect_allowed?('http://a.com')
      WIRING.install!
      print WebMock.net_connect_allowed?('http://a.com') == before
    RUBY
  end

  def test_worker_threads_are_isolated_even_when_configured
    assert_equal '0', run_wiring(<<~RUBY)
      require 'fast_rspec/batteries/webmock'
      WebMock.disable_net_connect!
      WIRING.install!
      Thread.new do
        FastRspec::Runner::Hooks.run(:worker_boot, 1)
        WebMock.stub_request(:get, 'a.com')
      end.join
      print WebMock::StubRegistry.instance.request_stubs.size
    RUBY
  end

  private

  def run_wiring(code)
    setup = "require 'fast_rspec'; require 'fast_rspec/batteries/webmock/wiring'; " \
            'WIRING = FastRspec::Batteries::WebMock::Wiring; '
    out, status = Open3.capture2e(RbConfig.ruby, '-W0', "-I#{LIB}/compat", "-I#{LIB}", '-e', setup + code)

    assert_predicate status, :success?, out
    out
  end
end
