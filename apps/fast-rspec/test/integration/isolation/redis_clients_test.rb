# frozen_string_literal: true

require_relative 'redis_helper'

# What apps put between themselves and Redis. Eight workers get one database each: the second one
# of the app is a prefix.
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
    results = with_redis do |_|
      require 'active_support/all'
      require 'action_cable'
      ActiveSupport.on_load(:action_cable) do
        self.cable = { adapter: 'redis', url: ENV.fetch('REDIS_URL'), channel_prefix: 'app' }.with_indifferent_access
        self.logger = Logger.new(nil)
      end
      run_workers do
        id = FastRspec::Runner.worker_id
        received = Queue.new
        subscribed = Queue.new
        ActionCable.server.pubsub.subscribe('chat', ->(message) { received << message }, -> { subscribed << true })
        subscribed.pop
        everybody('subscribed')
        ActionCable.server.broadcast('chat', id)
        first = received.pop(timeout: 10)
        everybody('sent')
        sleep 0.1
        [first, received.size]
      end
    end

    assert_equal({ 0 => ['0', 0], 1 => ['1', 0], 2 => ['2', 0] }, results)
  end

  # Waits until every worker is here.
  def everybody(place)
    FileUtils.touch("#{place}#{FastRspec::Runner.worker_id}")
    sleep 0.01 until Dir["#{place}*"].size == WORKERS
  end
end
