# frozen_string_literal: true

require_relative 'redis_helper'

# What apps put between themselves and Redis.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class RedisClientsTest < Minitest::Test
  include RedisHelper

  def test_sidekiq_beside_a_cache_store
    results = with_redis do |_|
      require 'sidekiq/api'
      require 'sidekiq/scheduled'
      require 'active_support'
      require 'active_support/cache'
      Sidekiq.default_configuration.logger.level = Logger::ERROR
      Sidekiq.configure_client { |config| config.redis = { url: "#{redis_url}/1" } }
      cache = ActiveSupport::Cache::RedisCacheStore.new(url: "#{redis_url}/2")
      run_workers(workers: 8, units: 8) do
        2.times { Sidekiq::Client.push('class' => 'Job', 'args' => []) }
        Sidekiq::Client.push('class' => 'Job', 'args' => [], 'at' => Time.now.to_f + 0.1)
        cache.write('page', FastRspec::Runner.worker_id)
        sleep 0.15
        Sidekiq::Scheduled::Enq.new(Sidekiq.default_configuration).enqueue_jobs
        page = cache.read_multi('page').values
        cache.delete_matched('pag*')
        gone = cache.read('page')
        cache.increment('hits')
        cache.clear
        [page == [FastRspec::Runner.worker_id], gone, cache.exist?('hits'), Sidekiq::Queue.new.size,
         Sidekiq::ScheduledSet.new.size, Sidekiq::Queue.new.map(&:klass).uniq]
      end
    end

    assert_equal([[true, nil, false, 3, 0, ['Job']]], results.values.uniq)
  end

  def test_connection_pools
    results = with_redis do |_|
      require 'redis-client'
      pools = [1, 2].map do |database|
        RedisClient.config(url: "#{redis_url}/#{database}").new_pool(size: 3, timeout: 10)
      end
      run_workers(workers: 8) do
        pools.each do |pool|
          threads = Array.new(6) do
            Thread.new { pool.call('INCR', 'count') && pool.pipelined { |pipe| pipe.call('INCR', 'count') } }
          end
          threads.each(&:join)
        end
        pools.map { |pool| [pool.call('GET', 'count'), pool.scan.to_a] }
      end
    end

    assert_equal([[['12', ['count']]] * 2], results.values.uniq)
  end

  # As fakeredis plugs into the redis gem before version 5: there is no server to divide.
  class Memory
    def self.connect(_options) = new
    def initialize = @replies = []
    def connected? = true
    def disconnect = nil
    def timeout=(_seconds); end
    def write(command) = @replies << command.join(' ')
    def read = @replies.shift
  end

  def test_a_driver_that_keeps_everything_in_memory
    results = in_project do
      require 'redis'
      next if Redis::VERSION >= '5' # which has no such drivers

      Redis::Connection.const_set(:Memory, Memory)
      redis = Redis.new(db: 5, driver: Memory)
      run_workers { redis._client.call([:get, 'x']) }
    end
    skip 'the redis gem 5 has no drivers of this kind' unless results

    assert_equal(['get x'], results.values.uniq)
  end

  # Channels belong to the server, not to one of its databases.
  def test_action_cable
    results, said = with_action_cable('redis') { listen { run_workers { broadcasts(1) } } }

    assert_equal({ 0 => %w[0], 1 => %w[1], 2 => %w[2] }, results)
    assert_empty(said)
  end

  # One thread reads the WebSockets of all of them, so there is no telling whose a subscription is.
  def test_action_cable_with_worker_threads
    results, said = with_action_cable('redis') { listen { run_workers(pool: :thread) { broadcasts(3) } } }

    assert_equal([%w[0 1 2]], results.values.uniq)
    assert_equal(1, said.size, said)
    assert_match(/all worker threads share the channels of Action Cable/, said.first)
  end

  def test_action_cable_without_redis
    said = with_action_cable('async') do
      listen { run_workers(pool: :thread) { ActionCable.server.config.cable.fetch('adapter') } }.last
    end

    assert_empty(said)
  end

  def with_action_cable(adapter)
    with_redis do |_|
      require 'active_support/all'
      require 'action_cable'
      ActiveSupport.on_load(:action_cable) do
        self.cable = { adapter: adapter, url: ENV.fetch('REDIS_URL'), channel_prefix: 'app' }.with_indifferent_access
        self.logger = Logger.new(nil)
      end
      yield
    end
  end

  # What a worker receives when each of them has sent its number: as many as expected, or more.
  def broadcasts(expected)
    received = Queue.new
    subscribed = Queue.new
    ActionCable.server.pubsub.subscribe('chat', ->(message) { received << message }, -> { subscribed << true })
    subscribed.pop
    everybody('subscribed')
    ActionCable.server.broadcast('chat', FastRspec::Runner.worker_id)
    first = Array.new(expected) { received.pop(timeout: 10) }
    everybody('sent')
    sleep 0.1
    [*first, *Array.new(received.size) { received.pop }].sort
  end
end
