# frozen_string_literal: true

require 'securerandom'
require 'socket'
require_relative 'redis_helper'

# Servers that somebody else uses as well, that are slow, or careful. Nothing stays behind on them.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class RedisServerTest < Minitest::Test
  include RedisHelper

  # A staging server, or that of a colleague.
  def test_a_server_that_no_client_uses_is_not_contacted
    contacted = with_redis do |redis|
      other = TCPServer.new('127.0.0.1', 0)
      ENV['STAGING_REDIS_URL'] = "redis://127.0.0.1:#{other.addr[1]}/0"
      run_workers { redis.set('x', 1) }
      other.accept_nonblock(exception: false) != :wait_readable
    end

    refute(contacted)
  end

  # Nor does it matter what an earlier run may have noted down about it.
  def test_the_data_of_others_is_left_alone
    everywhere = (0..15).to_h { |number| [number, ['precious']] }
    seen, left = with_redis do |redis|
      aside do |other|
        everywhere.each_key { |number| other.select(number) && other.set('precious', 1) }
        other.sadd('fast_rspec:databases', (1..14).to_a)
      end
      seen = run_workers(workers: 8) do
        redis.set('x', 1)
        redis.flushall
        Redis.new(db: 14).flushdb
        redis.keys
      end
      [seen, contents]
    end
    everywhere[0] = %w[mine precious]
    everywhere[15] = %w[fast_rspec:databases precious]

    assert_equal([[]], seen.values.uniq)
    assert_equal(everywhere, left)
  end

  # A server for development, idle at the moment: Sidekiq waits for a job in an empty database.
  def test_a_database_that_somebody_waits_in
    popped = with_redis do |redis|
      reader, writer = IO.pipe
      developer = fork do
        waiting = (1..14).map do |number|
          Thread.new { writer.puts('job') if Redis.new(db: number).blpop('queue', timeout: 2) }
        end
        writer.puts('up')
        waiting.each(&:join)
        exit!(0)
      end
      await(reader, 1)
      aside { |other| sleep 0.05 until command(other, 'CLIENT', 'LIST').scan('cmd=blpop').size == 14 }
      run_workers { redis.lpush('queue', 'of a test') }
      Process.wait(developer)
      writer.close
      reader.read
    end

    assert_empty(popped)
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

  # As redis.conf's `timeout` has it. The second run must not take the first for a dead one.
  def test_a_server_that_closes_idle_connections
    kept = with_redis do |redis|
      aside { |other| other.config(:set, 'timeout', 1) }
      other = Redis.new(db: 5)
      reader, writer = IO.pipe
      first = fork do
        work = lambda do |_|
          20.times { |index| [redis, other].each { |client| client.set("k#{index}", 1) } && sleep(0.2) }
        end
        counts = run_workers(workers: 2, units: 2, work: work) { [redis.dbsize, other.dbsize] }
        writer.puts(counts.values.inspect)
        exit!(0)
      end
      sleep 2.5
      run_workers { [redis, other].each { |client| client.set('x', 1) } && redis.flushall }
      Process.wait(first)
      await(reader, 1).first
    ensure
      aside { |client| client.config(:set, 'timeout', 0) }
    end

    assert_equal('[[20, 20], [20, 20]]', kept)
  end

  # Redis is busy for longer than clients wait by default; the app's are told to wait.
  def test_a_slow_server
    results = with_redis(timeout: 10) do |redis|
      other = Redis.new(timeout: 10, db: 5)
      run_workers(workers: 2) do
        redis.ping
        FileUtils.touch("ready#{FastRspec::Runner.worker_id}")
        sleep 0.01 until Dir['ready*'].size == 2
        command(redis, 'CLIENT', 'PAUSE', '3000', 'ALL') if FastRspec::Runner.worker_id.zero?
        sleep 0.2
        other.set('x', 1) && other.get('x')
      end
    end

    assert_equal(['1'], results.values.uniq)
  end

  def test_what_exit_handlers_write_goes_too
    left = with_redis do |redis|
      run_workers do
        at_exit { redis.set('late', 1) && Redis.new(db: 3).set('late', 1) }
        nil
      end
      contents
    end

    assert_equal({ 0 => ['mine'] }, left)
  end

  # Servers are told to forget dangerous commands, or not to let everybody have them.
  def test_a_user_who_may_not_flush
    user = "frs_careful_#{SecureRandom.hex(4)}"
    password = SecureRandom.hex(16)
    results, left = with_redis do |redis|
      command(redis, 'ACL', 'SETUSER', user, 'on', ">#{password}", '~*', '&*', '+@all',
              '-flushdb', '-flushall', '-keys')
      ENV['REDIS_URL'] = "#{redis_url.sub('://', "://#{user}:#{password}@")}/2"
      careful = Redis.new
      results = run_workers { careful.set('x', 1) && careful.scan_each.to_a }
      ENV['REDIS_URL'] = "#{redis_url}/0"
      [results, contents]
    ensure
      command(redis, 'ACL', 'DELUSER', user)
    end

    assert_equal([['x']], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # Only the next day is it certain that nobody works with them any more.
  def test_what_a_killed_run_leaves_is_cleared_away_a_day_later
    keys, later, left = with_redis do |redis|
      other = Redis.new(db: 5)
      reader, writer = IO.pipe
      pid = fork do
        Process.setpgrp
        run_workers(units: 3, work: lambda { |_|
          [redis, other].each { |client| client.set('left', 1) }
          writer.puts('ready')
          sleep
        })
      end
      await(reader, 3)
      Process.kill('KILL', -pid)
      Process.wait(pid)
      seen = lambda do
        run_workers { [redis, other].map(&:keys) }.values.flatten + contents.values.flatten.grep(/:left\z/)
      end
      keys = seen.call
      aside do |client|
        [0, 5].each do |number|
          client.select(number)
          client.zrange('fast_rspec:namespaces', 0, -1).each do |prefix|
            client.zincrby('fast_rspec:namespaces', -90_000, prefix)
          end
        end
      end
      [keys, seen.call, contents]
    end

    assert_equal(6, keys.size, keys)
    assert_empty(later)
    assert_equal({ 0 => ['mine'] }, left)
  end
end
