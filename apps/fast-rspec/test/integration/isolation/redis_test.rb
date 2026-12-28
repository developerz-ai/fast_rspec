# frozen_string_literal: true

require 'securerandom'
require_relative 'redis_helper'

# rubocop:disable-next Metrics/AbcSize -- a test here is a scenario told from start to end
class RedisIsolationTest < Minitest::Test
  include RedisHelper

  def test_each_worker_has_keys_of_its_own
    results, parent = with_redis do |redis|
      work = lambda do |_|
        redis.incr('count')
        Redis.new.incr('count')
        sleep 0.02
      end
      results = run_workers(work: work) { [redis.get('count').to_i, redis.get('mine'), ENV.fetch('REDIS_URL')] }
      [results, redis.keys]
    end

    assert_equal(24, results.values.sum(&:first))
    assert_equal([[nil, "#{redis_url}/0"]], results.values.map { |row| row.drop(1) }.uniq)
    assert_equal(['mine'], parent)
  end

  def test_flushall_and_select_stay_in_the_worker
    results, survivors = with_redis do |redis|
      aside { |other| other.select(5) && other.set('precious', 1) }
      results = run_workers do
        redis.select(5)
        redis.set('x', 1)
        redis.flushall
        redis.pipelined(&:flushall)
        gone = redis.keys
        command(redis, 'RESET')
        redis.set('last', 1)
        [gone, redis.keys, Redis.new(db: 0).keys]
      end
      [results, contents]
    end

    assert_equal([[[], ['last'], ['last']]], results.values.uniq)
    assert_equal({ 0 => ['mine'], 5 => ['precious'] }, survivors)
  end

  # What a serial run says of commands that lack something.
  def test_errors
    commands = [%w[GET], %w[RENAME mine], %w[MSET mine], %w[KEYS], %w[SCAN], %w[EVAL], %w[EVAL x], %w[EVALSHA x],
                %w[SCRIPT LOAD], %w[MOVE mine], %w[COPY mine], %w[SWAPDB 1], %w[ZUNIONSTORE x], %w[SORT],
                %w[FCALL f 3 mine], %w[XREADGROUP GROUP g c STREAMS events >]]
    serial, results = with_redis do |redis|
      messages = lambda do
        commands.map do |words|
          command(redis, *words).inspect
        rescue Redis::CommandError => e
          [e.class.name, e.message]
        end
      end
      [messages.call, run_workers(&messages)]
    end

    assert_equal(commands.zip(serial), commands.zip(results.values.first))
    assert_equal(1, results.values.uniq.size)
  end

  # As helpers do for all tests, so that tokens are known.
  def test_a_secure_random_that_is_none
    results = with_redis do |redis|
      SecureRandom.define_singleton_method(:hex) { |size = 16| 'ab' * size }
      run_workers do
        redis.set('x', FastRspec::Runner.worker_id)
        sleep 0.3 # while the others do the same
        redis.get('x').to_i
      end
    end

    assert_equal({ 0 => 0, 1 => 1, 2 => 2 }, results)
  end

  def test_a_client_the_workers_load_themselves_is_confined_too
    survivors = with_redis(load: false) do
      run_workers do
        require 'redis'
        Redis.new.flushall
      end
      aside(&:keys)
    end

    assert_equal(['mine'], survivors)
  end

  # Nothing about the server is known before, but for REDIS_URL.
  def test_clients_that_are_made_after_the_workers
    counts, left = with_redis(load: false) do
      require 'redis'
      work = ->(_) { Redis.new.incr('count') && sleep(0.02) }
      [run_workers(work: work) { Redis.new.get('count').to_i }, contents]
    end

    assert_equal(12, counts.values.sum, counts)
    assert_equal({ 0 => ['mine'] }, left)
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
      union: 3, script: '1', encoding: 'int', multi: ['OK', %w[a b]], stream: ['events'],
      piped: ['fast_rspec:value', ['v']], popped_value: ['values', 'fast_rspec:x'], numbered_key: 3, flushed: []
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
      stream: stream(redis), **values_like_keys(redis), flushed: redis.flushdb && redis.keys }
  end

  # Values, and arguments that are not keys, that look like what the namespace adds or removes.
  def values_like_keys(redis)
    prefix = "fast_rspec:w#{FastRspec::Runner.worker_id}:"
    redis.set('v', "#{prefix}value")
    redis.rpush('values', "#{prefix}x")
    redis.zadd('2', [[1, 'n']])
    piped = redis.pipelined { |pipe| pipe.get('v') && pipe.keys('v') }
    { piped: piped.then { |value, keys| [value.sub(prefix, 'fast_rspec:'), keys] },
      popped_value: redis.blpop('values', timeout: 1).then { |key, value| [key, value.sub(prefix, 'fast_rspec:')] },
      numbered_key: redis.zunionstore('z4', %w[2 z1]) }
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

  def test_more_workers_than_databases
    counts = with_redis do |redis|
      run_workers(workers: 17, units: 34, work: lambda { |_|
        redis.incr('count') && all_have_begun(17)
      }) { redis.get('count').to_i }
    end

    assert_equal(17, counts.size)
    assert_equal(34, counts.values.sum)
  end

  def test_a_parallelize_setup_block_that_mentions_redis_wins
    left = with_redis do
      require 'active_support'
      require 'active_support/testing/parallelization'
      File.write('hook.rb', <<~RUBY)
        ActiveSupport::Testing::Parallelization.after_fork_hook do |worker|
          $redis = Redis.new(db: worker + 4)
        end
      RUBY
      load './hook.rb'
      run_workers { Redis.new(db: FastRspec::Runner.worker_id + 4).set('x', 1) }
      contents
    end

    assert_equal({ 0 => ['mine'], 4 => ['x'], 5 => ['x'], 6 => ['x'] }, left)
  end

  # The kredis gem registers one in every Rails app that has it, for its own keys alone.
  def test_a_parallelize_setup_block_for_kredis_leaves_the_other_clients_to_us
    counts, left = with_redis do |redis|
      require 'active_support'
      require 'active_support/testing/parallelization'
      Object.const_set(:Kredis, Struct.new(:global_namespace).new)
      File.write('hook.rb', <<~RUBY)
        ActiveSupport::Testing::Parallelization.after_fork_hook { |worker| Kredis.global_namespace = "test-\#{worker}" }
      RUBY
      load './hook.rb'
      [run_workers(work: ->(_) { redis.incr('count') && sleep(0.02) }) { redis.get('count').to_i }, contents]
    end

    assert_equal(12, counts.values.sum, counts)
    assert_equal({ 0 => ['mine'] }, left)
  end

  def test_an_after_parallel_fork_block_that_mentions_redis_wins
    urls, left = with_redis do
      require 'fast_rspec/minitest/parallel_fork'
      File.write('hook.rb', <<~RUBY)
        Minitest.after_parallel_fork do |worker|
          ENV['REDIS_URL'] = ENV['REDIS_URL'].sub(/\\d+\\z/, (worker + 4).to_s)
        end
      RUBY
      load './hook.rb'
      urls = run_workers { Redis.new.set('x', 1) && ENV.fetch('REDIS_URL')[%r{/(\d+)\z}, 1].to_i }
      [urls, contents]
    end

    assert_equal({ 0 => 4, 1 => 5, 2 => 6 }, urls)
    assert_equal({ 0 => ['mine'], 4 => ['x'], 5 => ['x'], 6 => ['x'] }, left)
  end

  def record(commands)
    Module.new do
      define_method(:call) do |command, config, &block|
        commands << command.first
        super(command, config, &block)
      end
      define_method(:call_pipelined) do |pipeline, config, &block|
        commands.concat(pipeline.map(&:first))
        super(pipeline, config, &block)
      end
    end
  end

  def test_middlewares_registered_before_the_workers_exist_still_run
    seen = with_redis do
      require 'redis-client'
      redis = RedisClient.config(url: ENV.fetch('REDIS_URL')).new_client
      commands = []
      RedisClient.register(record(commands))
      run_workers do
        redis.pipelined { |pipeline| pipeline.call('INCR', 'count') }
        redis.call('GET', 'count')
        commands
      end
    end

    # Nothing of what is asked on the side.
    assert_equal([%w[HELLO INCR GET]], seen.values.uniq)
  end
end
