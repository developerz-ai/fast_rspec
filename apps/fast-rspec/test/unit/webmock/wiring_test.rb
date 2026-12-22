# frozen_string_literal: true

require 'open3'
require 'rbconfig'

class WebMockWiringTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)

  def test_curb_short_write_is_an_error_for_ordinary_bodies
    assert_equal '23', run_wiring(<<~RUBY)
      require 'webmock'
      module Curl
        class Easy; end
        class Multi; end
      end
      require 'fast_rspec/batteries/webmock/adapters/curb'
      easy = Curl::WebMockCurlEasy.allocate
      easy.instance_variable_set(:@webmock_response, { pieces: ['hello'], streamed: false, result: 0, header: '' })
      easy.instance_variable_set(:@webmock_callbacks, { body: ->(_) { 1 } })
      easy.send(:webmock_deliver_response)
      print easy.last_result
    RUBY
  end

  def test_httpclient_async_recorder_passes_errors_through
    assert_equal 'true', run_wiring(<<~RUBY)
      require 'webmock'
      class HTTPClient; end
      require 'fast_rspec/batteries/webmock/adapters/httpclient'
      queue = []
      recorder = WebMock::HttpLibAdapters::HTTPClientAdapter::RecordingConnection.new(queue)
      error = RuntimeError.new('failure')
      recorder.push(error)
      print queue.first.equal?(error)
    RUBY
  end

  def test_httpclient_pending_requests_match_headers
    assert_equal 'second', run_wiring(<<~RUBY)
      require 'webmock'
      class HTTPClient; end
      require 'fast_rspec/batteries/webmock/adapters/httpclient'
      signature = Struct.new(:method, :uri, :body, :headers)
      first = signature.new(:get, 'http://a.test', '', { 'Authorization' => 'first' })
      second = signature.new(:get, 'http://a.test', '', { 'Authorization' => 'second' })
      adapter = Object.new.extend(WebMock::HttpLibAdapters::HTTPClientAdapter::Interception)
      adapter.instance_variable_set(:@webmock_pending, [[first, 'first'], [second, 'second']])
      adapter.define_singleton_method(:signature_of) { |_| second }
      print adapter.send(:take_pending, Object.new).last
    RUBY
  end

  def test_nested_httpclient_filtering_keeps_the_outer_filter_guard
    assert_equal '[true, true, true]', run_wiring(<<~RUBY)
      require 'webmock'
      class HTTPClient; end
      require 'fast_rspec/batteries/webmock/adapters/httpclient'
      adapter = Object.new.extend(WebMock::HttpLibAdapters::HTTPClientAdapter::Interception)
      seen = []
      adapter.send(:filtered) do
        seen << Thread.current[:webmock_request_filtered]
        adapter.send(:filtered) { seen << Thread.current[:webmock_request_filtered] }
        seen << Thread.current[:webmock_request_filtered]
      end
      print seen.inspect
    RUBY
  end

  def test_httpclient_filter_collection_preserves_enumerator_contract
    assert_equal 'true', run_wiring(<<~RUBY)
      require 'webmock'
      class HTTPClient; end
      require 'fast_rspec/batteries/webmock/adapters/httpclient'
      filters = [Object.new].extend(WebMock::HttpLibAdapters::HTTPClientAdapter::OnceFiltered)
      Thread.current[:webmock_request_filtered] = true
      print filters.each.is_a?(Enumerator) && filters.collect.is_a?(Enumerator)
    RUBY
  end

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

  def test_a_worker_thread_lets_go_of_its_stubs_when_it_exits
    assert_equal 'true', run_wiring(<<~RUBY)
      require 'fast_rspec/batteries/webmock'
      WIRING.install!
      Thread.new do
        FastRspec::Runner::Hooks.run(:worker_boot, 1)
        WebMock.stub_request(:get, 'a.com')
        FastRspec::Runner::Hooks.run(:worker_exit, 1)
      end.join
      print WebMock::Scope.instance_variable_get(:@isolated).empty?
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
