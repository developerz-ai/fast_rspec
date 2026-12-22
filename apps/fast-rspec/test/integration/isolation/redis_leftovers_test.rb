# frozen_string_literal: true

require_relative 'redis_helper'

# Nothing of ours stays on a server, however a worker ends.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class RedisLeftoversTest < Minitest::Test
  include RedisHelper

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

  # Killed for want of memory, say. The others go on using theirs.
  def test_the_keys_of_a_worker_that_is_killed
    died, left = with_redis do |redis|
      other = Redis.new(db: 5)
      work = lambda do |unit|
        [redis, other].each { |client| client.set('unit', unit) }
        sleep 0.1
        raise 'keys are gone' unless [redis, other].all? { |client| client.get('unit') == unit.to_s }
        next unless unit.zero? && !File.exist?('died')

        FileUtils.touch('died')
        Process.kill('KILL', Process.pid)
      end
      run_workers(work: work)
      [File.exist?('died'), contents]
    end

    assert(died)
    assert_equal({ 0 => ['mine'] }, left)
  end

  # After its last test, so that nothing is said of it.
  def test_the_keys_of_a_worker_that_a_handler_ends
    left = with_redis do |redis|
      run_workers do
        redis.set('x', 1)
        at_exit { exit!(true) }
        nil
      end
      contents
    end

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

  # Whoever may not ask who is connected cannot know whether a run is over, however old its keys.
  def test_old_keys_and_a_user_who_may_not_list_clients
    old = 'fast_rspec:0123456789ab:'
    said, left = with_redis do |redis|
      aside do |other|
        other.select(2)
        other.zadd('fast_rspec:namespaces', 1, old)
        other.set("#{old}x", 1)
      end
      said = with_user(redis, '-@dangerous') { listen { run_workers { Redis.new.set('x', 1) } }.last }
      [said, contents]
    end

    assert_equal(1, said.size, said)
    assert_match(/keys of a run that was killed stay in Redis, which says: NOPERM/, said.first)
    assert_equal({ 0 => ['mine'], 2 => ["#{old}x", 'fast_rspec:namespaces'] }, left)
  end
end
