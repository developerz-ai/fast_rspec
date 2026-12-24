# frozen_string_literal: true

require_relative 'redis_helper'

# A Ractor reaches nothing of what the worker that has started it keeps on its part of Redis.
class RedisRactorsTest < Minitest::Test
  include RedisHelper

  def setup
    # Not loaded here: other tests in this process are about who loads it.
    old = Gem.loaded_specs.fetch('redis').version < Gem::Version.new('5')
    skip 'the client of the redis gem before 5 does not work in a Ractor' if old
    skip 'no Ractors here' unless defined?(Ractor)
  end

  def test_they_have_the_keys_of_their_worker
    results, left = with_redis do |redis|
      results = run_workers do
        redis.set('id', FastRspec::Runner.worker_id)
        script = ['EVAL', "return redis.call('INCR', KEYS[1])", 1, 'count']
        replies = in_ractor(redis_url, %w[INCR count], %w[GET id], script, %w[DBSIZE])
        [replies.map { |count, id, *rest| [count, id.to_i == FastRspec::Runner.worker_id, *rest] }, redis.get('count')]
      end
      [results, contents]
    end

    assert_equal([[[[1, true, 2, 2], [3, true, 4, 2]], '4']], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # Nobody but the Ractor has been on that server, or knows of it.
  def test_their_keys_do_not_stay_behind
    results, left = with_redis do
      [run_workers { in_ractor("#{redis_url}/5", %w[SET x 1], %w[KEYS *]) }, contents]
    end

    assert_equal([[['OK', ['x']]] * 2], results.values.uniq)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # Then nothing tells whose keys they would be.
  def test_they_are_refused_in_workers_that_are_threads
    results = with_redis { run_workers(pool: :thread) { in_ractor(redis_url, %w[GET mine]) } }

    assert_match(/\AFastRspec::Isolation::Error: .*FAST_RSPEC_WORKERS=1/, results.values.first)
  end

  private

  # The replies to the commands one by one, and to all of them in a pipeline.
  def in_ractor(url, *commands)
    Warning[:experimental] = false
    ractor = Ractor.new(url, commands) do |address, given|
      client = RedisClient.config(url: address).new_client
      [given.map { |command| client.call(*command) },
       client.pipelined { |pipe| given.each { |command| pipe.call(*command) } }]
    rescue StandardError => e
      "#{e.class}: #{e.message}"
    end
    ractor.respond_to?(:value) ? ractor.value : ractor.take
  end
end
