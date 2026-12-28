# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require_relative 'redis_helper'

# A server that does not let us tell the keys of the workers apart: one whose user may not use EVAL, or Dragonfly.
class RedisSharedKeysTest < Minitest::Test
  include RedisHelper

  RSPEC = File.expand_path('../../../exe/rspec', __dir__)

  # They would take the keys that the other workers are using, which no run in one process does. Nothing
  # goes out of a pipeline or a transaction with one in it, and the connection is as good as before.
  def test_flushes_where_the_workers_share_the_keys
    results, left = with_redis do |redis|
      results = with_user(redis, '-@scripting') do
        limited = Redis.new
        run_workers do
          limited.set('x', 1)
          errors = flushes(limited).map { |flush| assert_raises(FastRspec::Isolation::Error, &flush).message }
          [errors.map { |message| message[/does not send (\w+)/, 1] },
           limited.get('x'), limited.keys, limited.multi { |multi| multi.ping && multi.get('x') }]
        end
      end
      [results, contents]
    end

    assert_equal([[%w[FLUSHDB FLUSHALL SWAPDB FLUSHDB FLUSHDB], '1', ['x'], %w[PONG 1]]], results.values.uniq)
    assert_equal({ 0 => ['mine'], 2 => ['x'] }, left)
  end

  def flushes(redis)
    [-> { redis.flushdb }, -> { redis.flushall(async: true) }, -> { command(redis, 'swapdb', '2', '3') },
     -> { redis.pipelined { |pipe| pipe.set('sent', 1) && pipe.flushdb } },
     -> { redis.multi { |multi| multi.set('sent', 1) && multi.flushdb } }]
  end

  # No right would help there, so none is asked for.
  def test_dragonfly
    url = server('FAST_RSPEC_TEST_DRAGONFLY_URL')
    counter = "frs_#{SecureRandom.hex(4)}" # other runs may use the server as well
    results, said = in_project do
      require 'redis'
      listen { run_workers { share(Redis.new(url: url), counter) } }
    end

    assert_equal(['(but not on a Redis Cluster or Dragonfly)'], results.values.uniq)
    assert_equal(['takes a server that allows SCAN, TIME and COMMAND in scripts'],
                 said.map { |line| line[/takes a .*? in scripts|takes a user with a right/] })
    assert_match(/With FAST_RSPEC_DISABLE=redis nothing is refused/, said.first)
  end

  # Returns once every worker has counted, which takes the same key for all.
  def share(redis, counter)
    redis.multi { |multi| multi.incr(counter) && multi.expire(counter, 60) }
    sleep 0.01 until redis.get(counter) == WORKERS.to_s
    assert_raises(FastRspec::Isolation::Error) { redis.flushdb }.message[/\(but not on .*?\)/]
  end

  FLUSHING = <<~RUBY
    require 'redis'
    RSpec.configure { |config| config.before(:suite) { REDIS = Redis.new(**OPTIONS.call) } }
    3.times do |group|
      RSpec.describe("group \#{group}") do
        before { REDIS.flushdb }

        2.times do |number|
          it("keeps what it has \#{number}") do
            REDIS.set('x', group)
            sleep 0.1
            expect(REDIS.get('x')).to eq(group.to_s)
          end
        end
      end
    end
  RUBY

  # What the suite sees that flushes before each test, on such a server.
  def test_a_suite_that_flushes_where_the_workers_share_the_keys
    of_their_own = '{ db: 3 + ENV["TEST_ENV_NUMBER"].to_i }'
    several, one, apart = with_redis do |redis|
      with_user(redis, '-@scripting') do
        [['{}', { 'FAST_RSPEC_WORKERS' => '3' }], ['{}', { 'FAST_RSPEC_WORKERS' => '1' }],
         [of_their_own, { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_DISABLE' => 'redis' }]].map do |options, env|
          File.write('flushing_spec.rb', "OPTIONS = -> { #{options} }\n#{FLUSHING}")
          Open3.capture2e(env, RbConfig.ruby, RSPEC, 'flushing_spec.rb').first
        end
      end
    end

    assert_match(/^6 examples, 6 failures$/, several)
    assert_operator(several.scan('fast_rspec does not send FLUSHDB').size, :>=, 6)
    [one, apart].each { |output| assert_match(/^6 examples, 0 failures$/, output) }
  end
end
