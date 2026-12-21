# frozen_string_literal: true

require_relative 'helper'

# rubocop:disable-next Metrics/AbcSize, Minitest/MultipleAssertions -- a test here is a scenario told from start to end
class RedisIsolationTest < Minitest::Test
  include IsolationHelper

  # Runs with a client made before the workers exist, as apps make theirs.
  def with_redis(**options)
    url = redis_url
    in_project do
      require 'redis'
      ENV['REDIS_URL'] = "#{url}/0"
      redis = Redis.new(**options)
      redis.flushall
      redis.set('mine', 'untouched')
      yield redis
    end
  end

  def test_each_worker_has_a_logical_database
    results, parent = with_redis do |redis|
      work = lambda do |_|
        redis.incr('count')
        Redis.new.incr('count')
        sleep 0.02
      end
      results = run_workers(work: work) do
        database = redis.client(:info)[/ db=(\d+)/, 1].to_i if redis.respond_to?(:client)
        database ||= redis.call('CLIENT', 'INFO')[/ db=(\d+)/, 1].to_i
        [database, redis.get('count').to_i, redis.get('mine'), ENV.fetch('REDIS_URL')[%r{/(\d+)\z}, 1].to_i]
      end
      [results, redis.keys]
    end

    assert_equal({ 0 => 1, 1 => 2, 2 => 3 }, results.transform_values(&:first))
    assert_equal(24, results.values.sum { |row| row[1] })
    assert_equal([nil], results.values.map { |row| row[2] }.uniq)
    assert_equal(results.values.map(&:first), results.values.map(&:last))
    assert_equal(['mine'], parent)
  end

  def test_flushall_and_select_stay_in_the_worker
    survivors = with_redis do |redis|
      run_workers do
        redis.select(0)
        redis.flushall
        redis.pipelined(&:flushall)
        redis.set('last', 1)
      end
      redis.keys
    end

    assert_equal(['mine'], survivors)
  end

  def test_threads_share_a_client_but_not_keys
    results, leftovers = with_redis do |redis|
      work = lambda do |_|
        redis.incr('count')
        sleep 0.01
      end
      results = run_workers(pool: :thread, work: work) { commands(redis) }
      [results, redis.keys]
    end

    assert_equal(12, results.values.sum { |row| row.delete(:count) })
    expected = {
      keys: %w[a b count list], scan: %w[a b count list], size: 4, popped: %w[list 1], many: %w[1 2], random: true,
      union: 3, script: '1', encoding: 'int', multi: ['OK', %w[a b]], stream: ['events'], flushed: []
    }
    results.each_value { |row| expected.each { |key, value| assert_equal([key, value], [key, row[key]]) } }

    assert_equal(['mine'], leftovers)
  end

  def commands(redis)
    count = redis.get('count').to_i
    redis.mset('a', 1, 'b', 2)
    redis.rpush('list', [1, 2])
    { count: count, keys: redis.keys.sort, scan: redis.scan_each.to_a.sort, size: redis.dbsize,
      popped: redis.blpop('list', timeout: 1), many: redis.mget('a', 'b'), random: redis.exists?(redis.randomkey),
      union: union(redis), script: redis.eval("return redis.call('GET', KEYS[1])", keys: ['a']),
      encoding: redis.object(:encoding, 'a'),
      multi: redis.multi { |m| m.set('c', 1) && m.keys('[ab]') }.then { |ok, keys| [ok, keys.sort] },
      stream: stream(redis), flushed: redis.flushdb && redis.keys }
  end

  def union(redis)
    redis.zadd('z1', [[1, 'x'], [2, 'y']])
    redis.zadd('z2', [[1, 'z']])
    redis.zunionstore('z3', %w[z1 z2])
  end

  def stream(redis)
    redis.xadd('events', { 'n' => 1 })
    redis.xread('events', '0').keys
  end

  def test_workers_beyond_the_last_database_get_a_namespace
    counts = with_redis do |redis|
      run_workers(workers: 17, units: 34, work: lambda { |_|
        redis.incr('count') && sleep(0.05)
      }) { redis.get('count').to_i }
    end

    assert_equal(17, counts.size)
    assert_equal(34, counts.values.sum)
  end

  def test_a_parallelize_setup_block_that_mentions_redis_wins
    urls = with_redis do
      require 'active_support'
      require 'active_support/testing/parallelization'
      File.write('hook.rb', <<~RUBY)
        ActiveSupport::Testing::Parallelization.after_fork_hook do |worker|
          $redis = Redis.new(db: worker + 4)
        end
      RUBY
      load './hook.rb'
      run_workers { ENV.fetch('REDIS_URL') }
    end

    assert_equal(["#{redis_url}/0"], urls.values.uniq)
  end
end
