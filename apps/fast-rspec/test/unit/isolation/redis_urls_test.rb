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

  def test_shared_server_never_claims_a_database_that_a_later_client_can_use
    link = Object.new
    def link.ask_all(*) = ["id=1 db=0 name=\n", '']
    def link.ask(*) = 'OK'
    def link.ask_in(*) = ['OK']
    FastRspec::Runner.stub(:worker_id, 0) do
      claims = FastRspec::Isolation::Redis::Claims.new(link, 16, [])

      assert_raises(FastRspec::Isolation::Error) { claims.take }
    end
  end

  def test_rejected_server_closes_the_connection
    link = Object.new
    def link.ask(*) = 'redis_mode:standalone'
    def link.close = @closed = true
    def link.closed? = @closed
    servers = FastRspec::Isolation::Redis::Servers.new(Struct.new(:databases).new([0]))

    assert_raises(FastRspec::Isolation::Error) { servers.share('address') { link } }
    assert_predicate(link, :closed?)
  end

  def test_shared_server_is_rejected_before_any_slot_is_assigned
    later_client_data = { 'important' => 'keep' }
    link = Object.new
    link.define_singleton_method(:ask) { |*| later_client_data.clear }

    assert_raises(FastRspec::Isolation::Error) do
      FastRspec::Isolation::Redis::Share.new(link, [0])
    end

    assert_equal({ 'important' => 'keep' }, later_client_data)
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
