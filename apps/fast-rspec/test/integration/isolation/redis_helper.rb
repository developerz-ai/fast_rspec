# frozen_string_literal: true

require_relative 'helper'

module RedisHelper
  include IsolationHelper

  # Runs with a client made before the workers exist, as apps make theirs. The server must hold
  # nothing to begin with, for it is emptied afterwards.
  # `load: false` leaves the client for the workers to load; the server is seen to from a
  # process of its own then.
  def with_redis(load: true, **options)
    url = redis_url
    in_project do
      ENV['REDIS_URL'] = "#{url}/0"
      aside do |redis|
        used = redis.info('keyspace')
        if used.any?
          raise "FAST_RSPEC_TEST_REDIS_URL must name an empty server these tests may flush; it holds #{contents}"
        end

        redis.set('mine', 'untouched')
      end
      begin
        require 'redis' if load
        yield(load ? Redis.new(**options) : nil)
      ensure
        aside(&:flushall)
      end
    end
  end

  # In a process, and with a client, that isolation has no part in.
  def aside
    in_project do
      require 'redis'
      yield Redis.new
    end
  end

  # The runner starts only as many workers as the work is worth. Here all of them are there, side by
  # side: each has a unit, and waits for the others. Unless a test has work of its own for them.
  def run_workers(workers: WORKERS, **options, &report)
    return super if options.key?(:work)

    here = Dir.mktmpdir('units', '.')
    work = lambda do |unit|
      FileUtils.touch("#{here}/#{unit}")
      sleep 0.005 until Dir.children(here).size == workers
    end
    super(workers: workers, units: workers, work: work, **options, &report)
  end

  # What is on the server: the keys by database.
  def contents
    aside do |redis|
      redis.info('keyspace').keys.to_h do |name|
        redis.select(name.delete_prefix('db'))
        [name.delete_prefix('db').to_i, redis.keys.sort]
      end
    end
  end

  # Blocks until as many lines have come out of the pipe as were asked for.
  def await(reader, lines) = Array.new(lines) { reader.gets.chomp }

  # The redis gem has no method for every command, and before 5 `call` took an array.
  def command(redis, *arguments)
    Redis::VERSION < '5' ? redis._client.call(arguments) : redis.call(*arguments)
  end
end
