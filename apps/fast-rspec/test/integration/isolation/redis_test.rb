# frozen_string_literal: true

require 'securerandom'
require_relative 'redis_helper'

# rubocop:disable-next Metrics/AbcSize, Minitest/MultipleAssertions -- a test here is a scenario told from start to end
class RedisIsolationTest < Minitest::Test
  include RedisHelper

  def test_each_worker_has_a_logical_database
    results, parent = with_redis do |redis|
      work = lambda do |_|
        redis.incr('count')
        Redis.new.incr('count')
        sleep 0.02
      end
      results = run_workers(work: work) do
        [physical(redis), redis.get('count').to_i, redis.get('mine'), ENV.fetch('REDIS_URL')[%r{/(\d+)\z}, 1].to_i]
      end
      [results, redis.keys]
    end

    assert_equal(3, results.values.map(&:first).uniq.size)
    refute_includes(results.values.map(&:first), 0)
    assert_equal(24, results.values.sum { |row| row[1] })
    assert_equal([nil], results.values.map { |row| row[2] }.uniq)
    assert_equal(results.values.map(&:first), results.values.map(&:last))
    assert_equal(['mine'], parent)
  end

  def test_flushall_and_select_stay_in_the_worker
    refused, survivors = with_redis do |redis|
      refused = run_workers do
        redis.select(0)
        redis.flushall
        redis.pipelined(&:flushall)
        redis.set('last', 1)
        begin
          command(redis, 'RESET')
        rescue FastRspec::Isolation::Error => e
          e.class
        end
      end
      [refused, redis.keys]
    end

    assert_equal([FastRspec::Isolation::Error], refused.values.uniq)
    assert_equal(['mine'], survivors)
  end

  # Keys the namespace cannot find would go out unprefixed, into the database threads share.
  def test_a_command_whose_keys_cannot_be_found_is_refused
    user = "frs_limited_#{SecureRandom.hex(4)}"
    password = SecureRandom.hex(16)
    refused = with_redis do |redis|
      # EVAL, KEYS and DEL are how a worker clears its namespace when it ends.
      command(redis, 'ACL', 'SETUSER', user, 'on', ">#{password}", '~*', '+@connection', '+command',
              '-command|getkeys', '+zunionstore', '+eval', '+keys', '+del')
      limited = Redis.new(username: user, password: password)
      run_workers(pool: :thread) do
        limited.zunionstore('out', %w[a b])
      rescue FastRspec::Isolation::Error => e
        e.message[/cannot tell/]
      end
    ensure
      command(redis, 'ACL', 'DELUSER', user)
    end

    assert_equal(['cannot tell'], refused.values.uniq)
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

  # The kredis gem registers one in every Rails app that has it, for its own keys alone.
  def test_a_parallelize_setup_block_for_kredis_leaves_the_other_clients_to_us
    results = with_redis do
      require 'active_support'
      require 'active_support/testing/parallelization'
      Object.const_set(:Kredis, Struct.new(:global_namespace).new)
      File.write('hook.rb', <<~RUBY)
        ActiveSupport::Testing::Parallelization.after_fork_hook { |worker| Kredis.global_namespace = "test-\#{worker}" }
      RUBY
      load './hook.rb'
      run_workers { ENV.fetch('REDIS_URL') }
    end

    assert_equal(3, results.values.uniq.size, results)
    refute_includes(results.values, "#{redis_url}/0")
  end

  def test_an_after_parallel_fork_block_that_mentions_redis_wins
    urls = with_redis do
      require 'fast_rspec/minitest/parallel_fork'
      File.write('hook.rb', <<~RUBY)
        Minitest.after_parallel_fork do |worker|
          ENV['REDIS_URL'] = ENV['REDIS_URL'].sub(/\\d+\\z/, (worker + 4).to_s)
        end
      RUBY
      load './hook.rb'
      run_workers { ENV.fetch('REDIS_URL')[%r{/(\d+)\z}, 1].to_i }
    end

    assert_equal({ 0 => 4, 1 => 5, 2 => 6 }, urls)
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

    # Nothing of what is asked on the side, but for the choice of a database.
    assert_equal([%w[HELLO SELECT INCR GET]], seen.values.uniq)
  end
end
