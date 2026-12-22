# frozen_string_literal: true

require 'digest'
require_relative 'redis_helper'

# Scripts see the keys of their worker only, like every other command.
class RedisScriptsTest < Minitest::Test
  include RedisHelper

  def test_names_a_script_makes_up
    seen = in_workers do |redis|
      reply = redis.eval(<<~LUA, keys: ['a'], argv: %w[1 value])
        local made_up = 'job:' .. ARGV[1]
        local before = redis.call('GET', made_up)
        redis.call('SET', made_up, ARGV[2])
        redis.call('MSET', KEYS[1], #ARGV, 'b', KEYS[1])
        redis.call('ZADD', 'z1', 1, 'x')
        redis.call('zunionstore', 'z2', 2, 'z1', 'none')
        redis.call('RPUSH', 'list', 'b', 'a')
        redis.call('OBJECT', 'ENCODING', 'list')
        redis.call('XADD', 'events', '1-1', 'n', 1)
        return {tostring(before), redis.call('LPOP', 'list'), redis.pcall('GET', 'b'), redis.call('ZCARD', 'z2'),
                redis.call('XREAD', 'STREAMS', 'events', '0')[1][1]}
      LUA
      [*reply, redis.keys.sort, redis.get('job:1'), redis.get('a')]
    end

    assert_equal(['false', 'b', 'a', 1, 'events', %w[a b events job:1 list z1 z2], 'value', '2'], seen)
  end

  # Its reply names the key.
  def test_a_command_that_blocks_elsewhere
    asked = "EVAL \"return redis.call('BLPOP', 'none', 0)\" 0"
    skip 'scripts on this server may not call it' if plainly(asked).start_with?('-')

    seen = in_workers { |redis| redis.eval("redis.call('RPUSH', 'list', 'b') return redis.call('BLPOP', 'list', 0)") }

    assert_equal(%w[list b], seen)
  end

  def test_a_script_that_works_on_all_keys
    seen = in_workers do |redis|
      redis.mset('a', 1, 'b', 2, 'job:1', 3)
      found = redis.eval(<<~LUA)
        local keys = redis.call('KEYS', 'job:*')
        local page = redis.call('SCAN', '0', 'MATCH', '?', 'COUNT', 100)[2]
        table.sort(page)
        return {keys, page, redis.call('DBSIZE'), redis.call('EXISTS', redis.call('RANDOMKEY'))}
      LUA
      [found, redis.eval("return redis.call('FLUSHDB')"), redis.keys, redis.eval("return redis.call('RANDOMKEY')")]
    end

    assert_equal([[['job:1'], %w[a b], 3, 1], 'OK', [], nil], seen)
  end

  # They are no keys, though the server lists them as such.
  def test_channels
    uri = URI.parse(redis_url)
    reached = TCPSocket.open(uri.host, uri.port) do |listener|
      listener.puts('SSUBSCRIBE news')
      next if listener.gets.start_with?('-')

      in_workers { |redis| redis.eval("return redis.call('SPUBLISH', 'news', 'hi')") }
    end
    skip 'this server has no such channels' unless reached

    assert_equal(1, reached)
  end

  def test_commands_that_lack_a_key
    errors = in_workers do |redis|
      [%w[GET], %w[RENAME a], %w[KEYS], %w[SCAN]].map do |command|
        redis.eval('return redis.call(unpack(ARGV))', argv: command)
      rescue Redis::CommandError => e
        e.message[/wrong number of arg/i].to_s.downcase
      end
    end

    assert_equal(['wrong number of arg'] * 4, errors)
  end

  def test_scripts_by_their_digest
    script = "return redis.call('INCR', 'made_up')"
    digest = Digest::SHA1.hexdigest(script)
    seen = in_workers do |redis|
      unknown = begin
        redis.evalsha(digest)
      rescue Redis::CommandError => e
        e.message[/\ANOSCRIPT/]
      end
      [unknown, redis.script(:exists, digest), redis.script(:load, script), redis.script(:exists, digest),
       redis.evalsha(digest), redis.pipelined { |pipe| pipe.evalsha(digest.upcase) }, redis.get('made_up')]
    end

    assert_equal(['NOSCRIPT', false, digest, true, 1, [2], '2'], seen)
  end

  def test_errors_of_a_script
    seen = in_workers do |redis|
      messages = ["\n\nerror('oh')", "return redis.call('INCR', KEYS[1], 1, 2)", 'return nope(',
                  "return redis.call('ZUNIONSTORE', 'out', 9, 'a')"].map do |script|
        redis.eval(script, keys: ['x'])
      rescue Redis::CommandError => e
        e.message
      end
      [messages, redis.eval("return redis.pcall('NOPE')['err'] and 'caught'"),
       redis.eval("return redis.error_reply('MINE it is')")]
    rescue Redis::CommandError => e
      [messages, e.message]
    end

    expected = [/user_script:3: oh/, /wrong number of arg/i, /compiling script/, /syntax error/, /MINE it is/]

    seen.flatten.zip(expected) { |message, pattern| assert_match(pattern, message) }
  end

  private

  # Runs one block in each of three workers, beside data of somebody else. All must see the same.
  def in_workers
    results, left = with_redis do |redis|
      aside { |other| other.mset('a', 'theirs', 'job:1', 'theirs') }
      [run_workers { yield(redis) }, contents]
    end

    assert_equal({ 0 => ['a', 'job:1', 'mine'] }, left)
    assert_equal(1, results.values.uniq.size, results)
    results.values.first
  end
end
