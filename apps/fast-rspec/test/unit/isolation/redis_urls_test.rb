# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/isolation'

class RedisUrlsTest < Minitest::Test
  # Knows addresses, but has made no connection yet, or its connections are garbage by now.
  class Client
    def address(url) = [[nil, URI(url).host, URI(url).port], URI(url).path.delete('/').to_i]
    def used = []
    def link_to(_url) = nil
  end

  Servers = Struct.new(:shared) do
    def share(server) = shared << server
  end

  def test_the_server_of_redis_url_counts_before_any_client_has_connected
    servers = Servers.new([])
    with_env('REDIS_URL' => 'redis://a.test:6379/0', 'OTHER_URL' => 'redis://b.test:6379/0') do
      FastRspec::Isolation::Redis::Urls.new([Client.new]).move_to(servers)
    end

    assert_equal [[nil, 'a.test', 6379]], servers.shared
  end

  private

  def with_env(values)
    before = ENV.to_h
    ENV.update(values)
    yield
  ensure
    ENV.replace(before)
  end
end
