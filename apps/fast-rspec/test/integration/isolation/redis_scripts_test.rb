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

  # An option may be followed by a word that looks like another one.
  def test_a_pattern_that_is_also_an_option
    seen = in_workers do |redis|
      redis.set('MATCH', 1)
      [command(redis, 'SCAN', '0', 'MATCH', 'MATCH', 'COUNT', '10').last,
       redis.eval("return redis.call('SCAN', '0', 'MATCH', 'MATCH', 'COUNT', 10)[2]")]
    end

    assert_equal([['MATCH'], ['MATCH']], seen)
  end

  def test_a_script_that_empties_all_databases
    seen = in_workers do |redis|
      cache = Redis.new(db: 5)
      [redis, cache].each { |client| client.set('x', 1) }
      redis.eval("redis.call('FLUSHALL') redis.call('SET', 'after', 1)")
      [redis.keys, cache.keys, redis.eval("return redis.call('FLUSHALL', 'ASYNC')"), redis.keys]
    end

    assert_equal([['after'], [], 'OK', []], seen)
  end

  # A script may go to a database that no client is on, and which one it is in only the server knows.
  def test_databases_that_only_scripts_use
    seen = in_workers do |redis|
      elsewhere = "redis.call('SELECT', 7) redis.call('SET', 'x', 1)"
      left = "redis.call('SELECT', 7) return redis.call('KEYS', '*')"
      redis.eval(elsewhere)
      redis.flushall
      bare = redis.eval(left)
      redis.eval("redis.call('SELECT', 5) redis.call('SET', 'fast_rspec:here', 1)")
      redis.eval(elsewhere)
      redis.eval("redis.setresp(3) redis.call('FLUSHALL') redis.call('SET', 'y', 1)")
      [bare, redis.eval(left), redis.keys]
    end

    assert_equal([[], [], ['y']], seen)
  end

  # One worker swaps two databases, which the others and somebody else have keys in, too. Its script goes
  # on in the database it is in.
  def test_a_script_that_swaps_databases
    results, left = with_redis do |redis|
      aside { |other| [0, 7].each { |database| other.select(database) && other.set('x', "theirs in #{database}") } }
      results = run_workers { swap_databases(redis, FastRspec::Runner.worker_id.zero? ? [0, '7'] : [7, 7]) }
      [results, aside { |other| [0, 7].map { |database| other.select(database) && other.get('x') } }]
    end

    assert_equal([['own in 7', 1], ['own in 0', 'own in 0'], [nil, nil]], results.delete(0))
    assert_equal([[['own in 0', 2], ['own in 7', nil], [nil, nil]]], results.values.uniq)
    assert_equal(['theirs in 0', 'theirs in 7'], left)
  end

  def swap_databases(redis, databases)
    there = "redis.call('SELECT', 7) return {redis.call('GET', 'x'), redis.call('GET', 'y')}"
    redis.mset('x', 'own in 0', 'y', 'own in 0')
    redis.eval("redis.call('SELECT', 7) redis.call('SET', 'x', 'own in 7')")
    here = redis.eval(<<~LUA, argv: databases)
      redis.call('SWAPDB', unpack(ARGV))
      return {redis.call('GET', 'x'), redis.call('DBSIZE')}
    LUA
    [here, redis.eval(there), redis.flushall && redis.eval(there)]
  end

  def test_swaps_that_the_server_would_refuse
    seen = in_workers do |redis|
      redis.set('x', 1)
      errors = [[0, 99], ['none', 0], [0]].flat_map do |databases|
        caught = redis.eval("return redis.pcall('SWAPDB', unpack(ARGV))['err']", argv: databases)
        raised = assert_raises(Redis::CommandError) { redis.eval("redis.call('SWAPDB', unpack(ARGV))", argv: databases) }
        [caught, raised.message].map { |message| message[/out of range|wrong number/i].downcase }
      end
      [errors, redis.keys]
    end

    assert_equal([(['out of range'] * 4) + (['wrong number'] * 2), ['x']], seen)
  end

  # Nor has a client been where a script moves or copies a key to.
  def test_databases_that_scripts_send_keys_to
    seen = in_workers do |redis|
      redis.mset('moved', 1, 'copied', 1)
      redis.eval(<<~LUA)
        redis.call('MOVE', 'moved', 8)
        redis.call('COPY', 'copied', 'copy', 'DB', 9)
        redis.call('SET', 'here', 1)
      LUA
      there = [8, 9].map { |database| "redis.call('SELECT', #{database}) return redis.call('KEYS', '*')" }
      before = [redis.keys.sort, *there.map { |script| redis.eval(script) }]
      redis.flushall
      [before, there.map { |script| redis.eval(script) }]
    end

    assert_equal([[%w[copied here], ['moved'], ['copy']], [[], []]], seen)
  end

  def test_flushes_that_the_server_would_refuse
    seen = in_workers do |redis|
      redis.set('x', 1)
      flushes = [%w[FLUSHALL typo], %w[FLUSHDB typo], %w[FLUSHDB ASYNC ASYNC]]
      scripts = flushes.map { |flush| ['EVAL', 'return redis.call(unpack(ARGV))', '0', *flush] }
      refused = (flushes + scripts).map do |call|
        command(redis, *call)
      rescue Redis::CommandError => e
        e.message[/syntax error/]
      end
      [refused, redis.keys, command(redis, 'FLUSHALL', 'async'), redis.keys]
    end

    assert_equal([['syntax error'] * 6, ['x'], 'OK', []], seen)
  end

  # In version 3 of the protocol streams come as a map, and what is said of a command as a set.
  def test_a_script_that_speaks_the_newer_protocol
    seen = in_workers do |redis|
      redis.xadd('events', { 'n' => 1 }, id: '1-1')
      redis.eval(<<~LUA)
        redis.setresp(3)
        local names = {}
        for name, entries in pairs(redis.call('XREAD', 'STREAMS', 'events', '0').map) do
          names[#names + 1] = name; names[#names + 1] = entries[1][1]
        end
        return names
      LUA
    end

    assert_equal(%w[events 1-1], seen)
  end

  # The prefix must not take the place of the key that is missing.
  def test_fewer_keys_than_the_script_is_said_to_get
    script = "return KEYS[1] or 'none'"
    seen = in_workers do |redis|
      digest = redis.script(:load, script)
      [['EVAL', script, '1'], ['EVALSHA', digest, '2', 'a']].map do |call|
        command(redis, *call)
      rescue Redis::CommandError => e
        e.message[/Number of keys can't be greater/]
      end
    end

    assert_equal(["Number of keys can't be greater"] * 2, seen)
  end

  # Each question takes the server as long as there are arguments, and meanwhile it answers nobody else.
  def test_a_script_that_names_many_keys_at_once
    found, asked = with_redis do |redis|
      aside { |other| other.config(:resetstat) }
      found = run_workers do
        redis.eval(<<~LUA)
          local names = {}
          for i = 1, 200 do names[i] = 'z' .. i end
          redis.call('ZADD', 'z7', 1, 'seven')
          redis.call('ZUNIONSTORE', '200', 200, unpack(names))
          return redis.call('ZRANGE', '200', 0, -1)
        LUA
      end
      statistics = aside { |other| other.info('commandstats') }
      [found.values.uniq, statistics.sum { |name, stats| name.start_with?('command') ? stats['calls'].to_i : 0 }]
    end

    assert_equal([['seven']], found)
    assert_operator(asked, :<, 100)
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
