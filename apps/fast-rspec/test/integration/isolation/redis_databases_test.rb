# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require_relative 'redis_helper'

# An app that keeps jobs, cache and sessions in databases of their own.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength, Minitest/MultipleAssertions -- a test here is a scenario told from start to end
class RedisDatabasesTest < Minitest::Test
  include RedisHelper

  # Redis has 16 databases. Two workers get enough of them, of eight each gets one and prefixes
  # for the rest, and threads get prefixes only.
  { few: [:fork, 2], many: [:fork, 8], threads: [:thread, 3] }.each do |name, (pool, workers)|
    define_method(:"test_databases_stay_apart_#{name}") do
      results, left = with_redis do |jobs|
        cache = Redis.new(db: 5)
        results = run_workers(pool: pool, workers: workers) do
          late = Redis.new(db: 6)
          [jobs, cache, late].each_with_index { |redis, index| redis.set('x', index) }
          sleep 0.05 # while the others do the same
          seen = [jobs, cache, late].map { |redis| [redis.get('x'), redis.keys, redis.dbsize, redis.scan_each.to_a] }
          cache.flushdb
          [seen, [jobs, cache, late].map { |redis| redis.get('x') }, jobs.flushall, late.keys]
        end
        [results, contents]
      end

      only_x = [['x'], 1, ['x']]
      expected = [[['0', *only_x], ['1', *only_x], ['2', *only_x]], ['0', nil, '2'], 'OK', []]

      assert_equal([expected], results.values.uniq)
      assert_equal({ 0 => ['mine'] }, left)
    end

    define_method(:"test_commands_that_name_a_database_#{name}") do
      results = with_redis do |redis|
        run_workers(pool: pool, workers: workers) { across_databases(redis) }
      end

      assert_equal([{ selected: [nil, 'in 3', 'in 0'], beyond: true, moved: [1, nil, 'in 0'], again: 0,
                      copied: ['in 3', 'in 3'], piped: ['OK', nil, 'OK', 'in 3'], multi: %w[OK OK OK] }],
                   results.values.uniq)
    end
  end

  # rubocop:disable-next Metrics/AbcSize -- as above
  def across_databases(redis)
    redis = Redis.new if FastRspec::Isolation.threads? # which database a client is on, its threads share
    found = {}
    redis.set('x', 'in 0')
    redis.select(3)
    found[:selected] = [redis.get('x'), redis.set('x', 'in 3') && redis.get('x'), redis.select(0) && redis.get('x')]
    found[:beyond] = begin
      redis.select(99)
    rescue Redis::CommandError => e
      e.message.include?('out of range') && redis.get('x') == 'in 0'
    end
    redis.select(4)
    redis.del('x')
    redis.select(0)
    found[:moved] = [command(redis, 'MOVE', 'x', '4').to_i, redis.get('x'), redis.select(4) && redis.get('x')]
    redis.select(3)
    found[:again] = command(redis, 'MOVE', 'x', '4').to_i
    command(redis, 'COPY', 'x', 'y', 'DB', '4')
    command(redis, 'COPY', 'x', 'z')
    found[:copied] = [redis.get('z'), redis.select(4) && redis.get('y')]
    found[:piped] = redis.pipelined { |pipe| [pipe.select(5), pipe.get('x'), pipe.select(3), pipe.get('x')] }
    found[:multi] = redis.multi { |multi| [multi.set('a', 1), multi.select(4), multi.set('b', 1)] }
    found
  end

  def test_swapdb
    few, many = with_redis do |redis|
      swap = lambda do
        redis.set('x', 1)
        command(redis, 'SWAPDB', '0', '1')
        [redis.get('x'), redis.select(1) && redis.get('x')]
      rescue FastRspec::Isolation::Error => e
        e.message
      end
      [run_workers(workers: 2, &swap), run_workers(workers: 8, &swap)]
    end

    assert_equal([[nil, '1']], few.values.uniq)
    assert_match(/SWAPDB 0 1: the server has too few databases/, many.values.uniq.join)
  end

  def test_scripts_transactions_and_blocking_commands_in_every_database
    results = with_redis do |_|
      clients = [0, 5].map { |database| Redis.new(db: database) }
      weights = { 'weight_a' => 3, 'weight_b' => 2, 'weight_c' => 1 }
      run_workers(workers: 8) do
        clients.map do |redis|
          redis.rpush('list', %w[c a b])
          redis.mapped_mset(weights)
          [redis.eval("return redis.call('LRANGE', KEYS[1], 0, -1)", keys: ['list']),
           redis.multi { |multi| multi.keys('li*') && multi.lpop('list') },
           redis.watch('list') { redis.multi { |multi| multi.llen('list') } },
           redis.blpop('list', timeout: 1),
           redis.rpush('list', %w[a c]) && redis.sort('list', by: 'weight_*', limit: [0, 9])]
        end
      end
    end

    expected = [%w[c a b], [['list'], 'c'], [2], %w[list a], %w[c b a]]

    assert_equal([[expected, expected]], results.values.uniq)
  end

  # A command that is sent again after the connection broke has been translated already.
  def test_a_lost_connection
    results = with_redis do |redis|
      other = Redis.new(db: 5)
      run_workers(workers: 8) do
        [redis, other].map do |client|
          client.set('x', client.equal?(redis) ? 0 : 5)
          client.select(client.equal?(redis) ? 5 : 0)
          break_connection(client)
          again = client.get('x')
          break_connection(client)
          [again, client.pipelined { |pipe| pipe.get('x') && pipe.keys }]
        end
      end
    end

    assert_equal(1, results.values.uniq.size, results)
    results.each_value do |main, other|
      # The redis gem before 5 goes back to the database selected last, later ones to the first.
      assert_includes([['0', ['0', ['x']]], [nil, [nil, []]]], main)
      assert_includes([['5', ['5', ['x']]], ['0', ['0', ['x']]]], other)
    end
  end

  def break_connection(redis)
    id = command(redis, 'CLIENT', 'ID').to_s
    raise 'not killed' unless aside { |other| command(other, 'CLIENT', 'KILL', 'ID', id).to_i == 1 }
  end

  # Clients made in a worker from its environment, and those made before, mean the same databases.
  def test_urls_in_the_environment
    results, urls = with_redis do |jobs|
      ENV['CACHE_URL'] = "#{redis_url}/5"
      ENV['UNUSED_URL'] = 'redis://127.0.0.1:1/3'
      cache = Redis.new(url: ENV.fetch('CACHE_URL'))
      results = [2, 8].map do |workers|
        run_workers(workers: workers) do
          jobs.set('x', 'job')
          cache.set('x', 'entry')
          port = URI.parse(ENV.fetch('REDIS_URL')).port
          number = URI.parse(ENV.fetch('REDIS_URL')).path.delete_prefix('/')
          [Redis.new.get('x'), Redis.new(url: ENV.fetch('CACHE_URL')).get('x'),
           Redis.new(port: port, db: number).get('x'),
           in_subprocess('REDIS_URL'), in_subprocess('CACHE_URL'), ENV.fetch('UNUSED_URL')]
        end
      end
      [results, ENV.values_at('REDIS_URL', 'CACHE_URL')]
    end
    unused = 'redis://127.0.0.1:1/3'

    assert_equal([%w[job entry job job entry] << unused], results.first.values.uniq)
    # Keys with a prefix are not to be found from outside; what is, is the worker's.
    assert_equal([%w[job entry job job job] << unused], results.last.values.uniq)
    assert_equal(["#{redis_url}/0", "#{redis_url}/5"], urls)
  end

  def in_subprocess(variable)
    script = "require 'redis'; print Redis.new(url: ENV.fetch('#{variable}')).get('x')"
    Open3.capture2(RbConfig.ruby, '-e', script).first
  end

  def test_a_database_with_data_in_it_is_left_alone
    numbers, left = with_redis do |redis|
      aside { |other| [14, 12].each { |number| other.select(number) && other.set('precious', 1) } }
      numbers = run_workers(workers: 3) do
        redis.flushall
        physical(redis)
      end
      [numbers, contents]
    end

    assert_empty(numbers.values & [0, 12, 14, 15])
    assert_equal({ 0 => ['mine'], 12 => ['precious'], 14 => ['precious'] }, left)
  end

  def test_stale_claim_and_connected_client_do_not_own_their_databases
    numbers, left = with_redis do |redis|
      aside do |other|
        other.select(15)
        other.sadd('fast_rspec:databases', '14')
        other.select(14)
        other.set('precious', 'new owner')
      end
      client = Redis.new(db: 13)
      client.ping
      numbers = run_workers(workers: 2) { physical(redis) }
      [numbers, contents]
    end

    refute_includes(numbers.values, 14)
    refute_includes(numbers.values, 13)
    assert_equal(['precious'], left[14])
  end

  def test_prefixed_key_not_owned_by_a_worker_is_not_reaped
    left = with_redis do |redis|
      redis.set('fast_rspec:1:0:invoice', 'precious')
      run_workers(pool: :thread) { redis.set('worker', 'value') }
      redis.get('fast_rspec:1:0:invoice')
    end

    assert_equal('precious', left)
  end

  def test_discarded_select_does_not_change_the_worker_database
    values = with_redis do |redis|
      run_workers(pool: :thread) do
        redis = Redis.new
        redis.set('x', 'in zero')
        command(redis, 'MULTI')
        command(redis, 'SELECT', '1')
        command(redis, 'DISCARD')
        redis.get('x')
      end
    end

    assert_equal(['in zero'], values.values.uniq)
  end

  def test_swapdb_with_an_unmapped_target_is_refused
    result = with_redis do |redis|
      run_workers(pool: :thread) do
        command(redis, 'SWAPDB', '0', '999')
      rescue FastRspec::Isolation::Error
        :refused
      end
    end

    assert_equal([:refused], result.values.uniq)
  end

  # Of this project or another one: a serial run would have the database its configuration names.
  def test_two_runs_at_once
    runs, left = with_redis do |redis|
      runs = Array.new(2) do |run|
        fork do
          work = ->(_) { redis.incr('count') && sleep(0.1) }
          counts = run_workers(workers: 5, work: work) { redis.get('count').to_i }
          File.write("run#{run}", counts.values.sum)
          exit!(0) # past the exit handlers of the test
        end
      end
      runs.each { |pid| Process.wait(pid) }
      [[File.read('run0'), File.read('run1')], contents]
    end

    assert_equal(%w[20 20], runs)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # What it does not need itself it leaves to later runs.
  def test_what_a_killed_run_leaves_is_not_seen_by_the_next
    found, left = with_redis do |redis|
      other = Redis.new(db: 5)
      reader, writer = IO.pipe
      pid = fork do
        Process.setpgrp
        run_workers(workers: 8, units: 8, work: lambda { |_|
          [redis, other].each { |client| client.set('left', 1) }
          writer.puts('ready')
          sleep
        })
      end
      8.times { reader.gets }
      Process.kill('KILL', -pid)
      Process.wait(pid)
      sleep 0.2 # until the server has noticed
      numbers = contents.keys - [0, 15]
      found = Array.new(2) do
        run_workers(workers: 8) { [physical(redis), redis.keys, other.keys] }.values.transpose
      end
      [[numbers, found], contents]
    end
    numbers, runs = found

    assert_equal(8, numbers.size)
    runs.each { |used, *keys| assert_equal([true, [[]]], [numbers.intersect?(used), keys.flatten(1).uniq]) }
    assert_empty(left.fetch(15, []).grep(/left/))
    assert_empty(left.keys - numbers - [0, 15])
  end
end
