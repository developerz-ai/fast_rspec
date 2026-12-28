# frozen_string_literal: true

require_relative 'redis_helper'

# An app that keeps jobs, cache and sessions in databases of their own.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class RedisDatabasesTest < Minitest::Test
  include RedisHelper

  { forks: [:fork, 8], threads: [:thread, 3] }.each do |name, (pool, workers)|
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
    results, left = with_redis do |redis|
      results = run_workers do
        redis.set('x', 1)
        redis.set('y', 'in 0', ex: 1000)
        Redis.new(db: 1).set('x', 2)
        command(redis, 'SWAPDB', '0', '1')
        [0, 1].map { |number| redis.select(number) && [redis.keys.sort, redis.get('x'), redis.ttl('y').positive?] }
      end
      [results, contents]
    end

    assert_equal([[[['x'], '2', false], [%w[x y], '1', true]]], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end

  def test_a_database_swapped_with_itself
    results = with_redis do |redis|
      run_workers do
        redis.set('x', 1)
        beyond = begin
          command(redis, 'SWAPDB', '99', '99')
        rescue Redis::CommandError => e
          e.message[/out of range/]
        end
        [command(redis, 'SWAPDB', '0', '0'), redis.keys, beyond]
      end
    end

    assert_equal([['OK', ['x'], 'out of range']], results.values.uniq)
  end

  # Nobody else is answered while a flush looks through a database: at 1,000 keys with each SCAN.
  def test_a_flush_and_what_others_have_in_another_database
    scans = with_redis do |_|
      aside do |other|
        other.eval("for i = 1, 20000 do redis.call('SET', 'theirs' .. i, 1) end")
        other.config(:resetstat)
      end
      run_workers do
        redis = Redis.new(db: 3)
        5.times { redis.set('x', 1) && redis.flushall }
      end
      aside { |other| other.info('commandstats').dig('scan', 'calls').to_i }
    end

    assert_operator(scans, :<, 100)
  end

  # The connection stays where it was, and so do the keys that are written next.
  def test_databases_that_were_selected_in_vain
    results = with_redis do |_|
      run_workers do
        discarded = Redis.new
        # The gem has no way to call it off that sends DISCARD.
        [%w[MULTI], %w[SELECT 5], %w[DISCARD]].each { |line| command(discarded, *line) }
        refused = Redis.new(db: 3)
        assert_raises(Redis::CommandError) { command(refused, 'SELECT', '99') }
        [discarded, refused].each { |redis| redis.set('x', 1) }
        discarded.flushall
        [discarded, refused].map { |redis| redis.get('x') }
      end
    end

    assert_equal([[nil, nil]], results.values.uniq)
  end

  # A connection is on one database. Others are of interest only until the server has answered.
  def test_the_databases_a_connection_may_be_on
    results = with_redis do |_|
      run_workers do
        seen = []
        recorder = Module.new do
          define_method(:apply) do |name, command, databases|
            seen << databases.dup
            super(name, command, databases)
          end
        end
        FastRspec::Isolation::Redis::Namespace.prepend(recorder)
        redis = Redis.new(db: 3)
        ['SELECT 98', 'GET x', 'SELECT 99', 'GET x', 'SELECT 4', 'GET x', 'MULTI', 'SELECT 5', 'GET x', 'DISCARD',
         'GET x', 'MULTI', 'SELECT 6', 'EXEC', 'GET x'].each do |line|
          command(redis, *line.split)
        rescue Redis::CommandError
          nil # there are 16
        end
        redis.pipelined { |pipe| pipe.select(1) && pipe.get('x') && pipe.select(2) }
        redis.get('x')
        seen
      end
    end

    assert_equal([[[3], [3], [4], [4, 5], [4], [6], [6, 1], [2]]], results.values.uniq)
  end

  # The server refuses these. Redis goes on with the transaction, Valkey since 8.1 gives it up.
  def test_a_transaction_with_commands_that_are_refused
    alone, results = with_redis do |redis|
      ask = lambda do
        [%w[MULTI], %w[RPUSH list a], %w[MULTI], %w[WATCH x], %w[BLPOP list 1], %w[EXEC], %w[LRANGE list 0 -1]]
          .map do |line|
            command(redis, *line)
          rescue Redis::CommandError => e
            e.message
          end
      end
      [ask.call, run_workers(&ask)]
    end

    assert_equal(%w[OK QUEUED], alone.first(2))
    assert_equal([alone], results.values.uniq)
  end

  # Else a command meant for it would be carried out in another one.
  def test_a_link_and_a_database_that_is_none
    before, after = with_redis do |_|
      link = FastRspec::Isolation::Redis.link(Redis::VERSION < '5' ? :LegacyClient : :Middleware, { url: redis_url })
      before = link.call_in(5, 'SET', 'x', 'five')
      assert_raises(*FastRspec::Isolation::Redis.command_errors) { link.call_in(99, 'SET', 'x', 'none') }
      [before, link.call_in(5, 'GET', 'x')]
    end

    assert_equal(%w[OK five], [before, after])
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

  # Clients made in a worker, in whatever way, and those made before mean the same databases.
  def test_a_number_means_the_same_in_a_url_and_by_itself
    results = with_redis do |jobs|
      ENV['CACHE_URL'] = "#{redis_url}/5"
      cache = Redis.new(url: ENV.fetch('CACHE_URL'))
      uri = URI.parse(redis_url)
      run_workers do
        jobs.set('x', 'job')
        cache.set('x', 'entry')
        seen = [Redis.new, Redis.new(url: ENV.fetch('CACHE_URL')), Redis.new(db: 5),
                Redis.new(host: uri.host, port: uri.port, db: 5)].map { |redis| redis.get('x') }
        (6..14).each { |number| Redis.new(db: number).flushdb }
        [seen, jobs.get('x'), cache.get('x')]
      end
    end

    assert_equal([[%w[job entry entry entry], 'job', 'entry']], results.values.uniq)
  end

  # They get there in ways that no connection of the app goes.
  def test_keys_in_databases_that_nobody_has_selected
    left = with_redis do |redis|
      run_workers do
        redis.mset('a', 1, 'b', 1)
        command(redis, 'COPY', 'a', 'b', 'REPLACE', 'DB', '6')
        redis.eval("redis.call('SELECT', 7) redis.call('SET', 'in 7', 1)")
        redis.eval("redis.call('MOVE', 'a', 8)")
      end
      contents
    end

    assert_equal({ 0 => ['mine'] }, left)
  end

  def test_a_process_that_a_test_forks
    results, left = with_redis do |_|
      results = run_workers do
        Process.wait(fork { Redis.new(db: 7).set('done', 1) && exit!(0) })
        seen = Redis.new(db: 7).get('done')
        Process.wait(fork { Redis.new(db: 8).set('done', 1) && exit!(0) })
        seen
      end
      [results, contents]
    end

    assert_equal(['1'], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end
end
