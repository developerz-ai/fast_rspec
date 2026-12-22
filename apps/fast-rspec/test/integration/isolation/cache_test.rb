# frozen_string_literal: true

require_relative 'helper'

# Active Support's cache stores. FAST_RSPEC_TEST_MEMCACHED_SERVER is a host and port, whose server
# these tests write to and flush: 127.0.0.1:11211.
class CacheIsolationTest < Minitest::Test
  include IsolationHelper

  STORES = %w[file memcached].freeze

  def store(kind)
    require 'active_support'
    require 'active_support/cache'
    return ActiveSupport::Cache::FileStore.new('cache') if kind == 'file'

    ActiveSupport::Cache::MemCacheStore.new(@memcached, namespace: 'app')
  end

  def setup = @memcached = (server('FAST_RSPEC_TEST_MEMCACHED_SERVER') if name.include?('memcached'))

  STORES.each do |kind|
    define_method(:"test_workers_see_and_clear_their_own_entries_#{kind}") do
      results, early = in_project do
        cache = store(kind)
        cache.clear
        cache.write('early', 1)
        work = lambda do |unit|
          20.times do |index|
            cache.write("entry#{index}", unit)
            cache.increment('count')
            sleep 0.005
            raise 'an entry of somebody else' unless cache.read("entry#{index}") == unit
          end
          raise 'a lost entry' unless cache.read_multi('entry3', 'entry4').values == [unit] * 2

          cache.clear
          raise 'not cleared' if cache.exist?('entry0')
        end
        [run_workers(work: work) { cache.read('count') }, cache.read('early')]
      end

      assert_equal([nil], results.values.uniq)
      assert_equal(1, early)
    end
  end

  # As helpers do for all tests, so that tokens are known.
  def test_memcached_with_a_secure_random_that_is_none
    results = in_project do
      cache = store('memcached')
      cache.clear
      SecureRandom.define_singleton_method(:hex) { |size = 16| 'ab' * size }
      work = lambda do |unit|
        cache.write('user', unit)
        sleep 0.1
        raise 'an entry of somebody else' unless cache.read('user') == unit
      end
      run_workers(work: work) { cache.clear && cache.read('user') }
    end

    assert_equal([nil], results.values.uniq)
  end

  # What a crashed worker had cached is not for the one that takes its place, and nothing stays.
  def test_directories
    strays, left = in_project do
      cache = store('file')
      FileUtils.touch('strays')
      work = lambda do |unit|
        writer = cache.read('page')
        File.write('strays', writer, mode: 'a') unless [nil, Process.pid].include?(writer)
        cache.write('page', Process.pid)
        next unless unit.zero? && !File.exist?('crashed')

        FileUtils.touch('crashed')
        Process.kill('KILL', Process.pid)
      end
      run_workers(workers: 2, units: 2, work: work) do
        at_exit { cache.write('late', 1) }
        nil
      end
      [File.read('strays'), Dir.children('cache')]
    end

    assert_empty(strays)
    assert_empty(left)
  end
end
