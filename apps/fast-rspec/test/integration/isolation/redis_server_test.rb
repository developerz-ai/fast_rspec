# frozen_string_literal: true

require 'timeout'
require_relative 'redis_helper'

# Servers that somebody else uses as well, that are slow, or careful. Nothing stays behind on them.
# rubocop:disable-next Metrics/AbcSize -- a test here is a scenario told from start to end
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

  # What others have there stays, and a flush has its place among the commands around it. That is why it
  # is one script, whatever the number of keys.
  def test_a_flush_and_what_others_have_in_the_same_database
    results, left = with_redis do |redis|
      aside { |other| other.eval("for i = 1, 20000 do redis.call('SET', 'theirs' .. i, 1) end") }
      results = run_workers do
        around = ->(pipe) { pipe.set('before', 1) && pipe.flushdb && pipe.set('after', 1) }
        [redis.pipelined(&around), redis.keys, redis.flushall, redis.multi(&around), redis.keys]
      end
      [results, aside(&:dbsize)]
    end

    assert_equal([[%w[OK OK OK], ['after'], 'OK', %w[OK OK OK], ['after']]], results.values.uniq)
    assert_equal(20_001, left)
  end

  # A server for development, idle at the moment: Sidekiq waits for a job in an empty database.
  def test_a_database_that_somebody_waits_in
    popped = with_redis do |redis|
      while_somebody_waits do
        run_workers { redis.lpush('queue', 'of a test') }
        sleep 0.2 # in which a job would arrive
      end
    end

    assert_empty(popped)
  end

  # With it goes the note that a database is in use.
  def test_a_flush_after_that_of_somebody_else
    left = with_redis do |redis|
      cache = Redis.new(db: 5)
      run_workers do
        cache.set('x', 1)
        aside { |other| other.select(5) && other.del(FastRspec::Isolation::Redis::Namespace::LIST) }
        redis.flushall
        cache.keys
      end
    end

    assert_equal([[]], left.values.uniq)
  end

  # In all databases but the first. Returns what has reached them in the meantime.
  def while_somebody_waits
    reader, writer = IO.pipe
    developer = fork do
      (1..14).map do |number|
        Thread.new { writer.puts('job') if Redis.new(db: number).blpop('queue', timeout: 60) }
      end.each(&:join)
    end
    aside do |other|
      Timeout.timeout(30) { sleep 0.05 until command(other, 'CLIENT', 'LIST').scan('cmd=blpop').size == 14 }
    end
    yield
    reader.read_nonblock(100, exception: false).then { |jobs| jobs == :wait_readable ? '' : jobs }
  ensure
    Process.kill('KILL', developer)
    Process.wait(developer)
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

  # Servers are told to forget dangerous commands, or not to let everybody have them. Without INFO
  # it is not known which databases there are.
  def test_a_user_with_few_rights
    results, said, left = with_redis do |redis|
      results, said = listen do
        [%w[-flushdb -flushall -keys], %w[-@dangerous]].flat_map do |rights|
          with_user(redis, *rights) do
            careful = Redis.new
            run_workers do
              careful.set('x', 1)
              careful.eval("redis.call('SELECT', 7) redis.call('SET', 'elsewhere', 1)")
              careful.scan_each.to_a
            end.values
          end
        end
      end
      [results, said, contents]
    end

    assert_equal([['x']], results.uniq)
    assert_empty(said)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # Then there is no telling keys apart. The tests get what they get in one process, and nothing of
  # ours stays that could not be deleted.
  { scripts: '-@scripting', scan: '-scan', command: '-command', getkeys: '-command|getkeys',
    keys: %w[resetkeys ~x* ~mine] }.each do |name, rights|
    define_method(:"test_a_user_with_too_few_rights_#{name}") do
      # Since Redis 7, as is ACL DRYRUN.
      older = name == :getkeys && plainly('ACL DRYRUN default PING').start_with?('-')
      skip 'this server has no rights for a single subcommand' if older

      results, said, left = with_redis do |redis|
        results, said = listen do
          with_user(redis, *rights) do
            limited = Redis.new
            run_workers { [limited.set('x', 1), limited.get('x'), Redis.new.zunionstore('x2', %w[x1 x3])] }
          end
        end
        [results, said, contents]
      end

      assert_equal([['OK', '1', 0]], results.values.uniq)
      assert_equal(1, said.size, said)
      assert_match(/\Afast_rspec: all workers share the keys on the Redis server .* FLUSHALL .* The server says: \S+/,
                   said.first)
      assert_match(/ takes a user with a right to EVAL, /, said.first)
      assert_equal({ 0 => ['mine'], 2 => ['x'] }, left)
    end
  end

  # An app with a server for its cache and another one for documents. Where the keys of a command are
  # is known to the server that has it: Redis has JSON since version 8.
  def test_two_servers_of_which_one_lacks_a_command
    old = server('FAST_RSPEC_TEST_OLD_REDIS_URL')
    skip 'this server has no JSON either' if plainly('JSON.GET none').start_with?('-')
    results, left = with_redis do |redis|
      older = Redis.new(url: old)
      results = run_workers do
        error = assert_raises(Redis::CommandError) { command(older, 'JSON.SET', 'document', '$', '1') }
        command(redis, 'JSON.SET', 'document', '$', Process.pid.to_s)
        sleep 0.05 # while the others do the same
        [error.message[/unknown command/], command(redis, 'JSON.GET', 'document') == Process.pid.to_s, redis.keys]
      end
      [results, contents]
    end

    assert_equal([['unknown command', true, ['document']]], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # Search and time series, which Redis has since version 8.
  def test_indexes_are_said_to_be_shared
    said = with_redis do |redis|
      next unless command(redis, 'COMMAND', 'INFO', 'FT.SEARCH').first

      listen do
        run_workers do
          [%w[FT.SEARCH none x], %w[TS.QUERYINDEX a=b]].each do |words|
            command(redis, *words)
          rescue Redis::CommandError
            nil # there is no such index
          end
        end
      end.last
    end
    skip 'this server has no search' unless said

    assert_equal(1, said.size, said)
    assert_match(/FT.SEARCH: all workers share the indexes/, said.first)
  end

  # It gets its keys from its primary, and loses them along with it.
  def test_a_replica
    results, said = with_redis do |redis|
      aside { |other| command(other, 'REPLICAOF', '127.0.0.1', '1') }
      listen { run_workers { [redis.get('mine'), redis.keys] } }
    ensure
      aside { |other| command(other, 'REPLICAOF', 'NO', 'ONE') }
    end

    assert_equal([[nil, []]], results.values.uniq)
    assert_empty(said)
  end

  # A run in one process beside this one has no prefix, and no workers.
  def test_somebody_who_flushes_for_real
    said = with_redis do |redis|
      quiet = listen { run_workers { redis.set('x', 1) && redis.flushall } }.last
      flushed = listen do
        run_workers do
          redis.set('x', 1)
          FileUtils.touch("set#{FastRspec::Runner.worker_id}")
          sleep 0.01 until Dir['set*'].size == WORKERS
          plainly('FLUSHDB') if FastRspec::Runner.worker_id.zero?
          sleep 0.3
        end
      end.last
      [quiet, flushed]
    end

    assert_empty(said.first)
    assert_equal(1, said.last.size, said)
    assert_match(/something has emptied a Redis database while the tests ran/, said.last.first)
  end
end
