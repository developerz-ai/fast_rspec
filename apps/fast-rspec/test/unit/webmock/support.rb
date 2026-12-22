# frozen_string_literal: true

require 'fast_rspec/batteries/webmock'

# WebMock on for one test, and everything back to its defaults afterwards.
module WebMockTestSupport
  include WebMock::API

  # VCR, once loaded by a test in this process, would refuse what it has no cassette for.
  def with_webmock(&block)
    return enable_webmock(&block) unless defined?(VCR) && !is_a?(VCRTestSupport)

    VCR.turned_off { enable_webmock(&block) }
  end

  def enable_webmock
    WebMock.enable!
    WebMock.disable_net_connect!
    yield
  ensure
    WebMock.reset!
    WebMock.reset_callbacks
    WebMock.disable!
    WebMock::Config.instance.allow_net_connect = nil
  end

  def get(url, headers = nil) = Net::HTTP.get_response(URI(url), headers)

  def assert_blocked(&)
    raised = begin
      yield
      nil
    rescue WebMock::NetConnectNotAllowedError => e
      e
    end

    refute_nil raised
    raised
  end
end
