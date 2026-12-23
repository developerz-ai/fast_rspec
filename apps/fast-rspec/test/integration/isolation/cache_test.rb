# frozen_string_literal: true

require 'minitest/mock'
require_relative 'helper'

# Active Support's cache stores. FAST_RSPEC_TEST_MEMCACHED_SERVER is a host and port, whose server
# these tests write to and flush: 127.0.0.1:11211.
class CacheIsolationTest < Minitest::Test
  include IsolationHelper

  STORES = %w[file memcached].freeze

  def store(kind)
    require 'active_support'
    require 'active_support/cache'
    require 'active_support/core_ext/object/blank' # which the store on disk forgets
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

  EARLY = { 'a' => 1, 'b' => 2, '.hidden' => 3, 'long' * 200 => 4, 'count' => 5 }.freeze

  # Two stores of one directory, named differently, with what the suite has written while it loaded.
  def early_stores
    stores = [store('file'), ActiveSupport::Cache::FileStore.new("#{File.expand_path('cache')}/")]
    stores.first.write_multi(EARLY)
    stores.first.write('old', 1, expires_in: 0.01)
    stores.first.write('hour', 1, expires_in: 3600)
    stores.first.write('versioned', 'one', version: 1)
    sleep 0.05
    stores
  end

  def test_entries_from_before_the_workers
    compare_with_a_serial_run do |cache|
      [cache.read('a'), cache.exist?('b'), cache.read_multi('a', '.hidden', 'none'), cache.read('long' * 200),
       cache.fetch('a') { raise 'not found' }, cache.write('b', 'other', unless_exist: true), cache.read('b'),
       cache.read('old'), cache.exist?('old'), cache.read('versioned', version: 1), cache.read('versioned', version: 2),
       cache.increment('count'), cache.decrement('count', 3), cache.read('count')]
    end
  end

  def test_entries_from_before_the_workers_that_are_deleted
    compare_with_a_serial_run do |cache, other|
      cache.write('a', 'new')
      [other.read('a'), cache.delete('a'), other.read('a'), cache.delete('a'), other.delete('b'), cache.exist?('b'),
       cache.delete_multi(%w[count none]), other.increment('count'), cache.fetch('.hidden', force: true) { 'anew' },
       other.read('.hidden')]
    end
  end

  def test_entries_from_before_the_workers_that_are_deleted_together
    compare_with_a_serial_run do |cache, other|
      cache.read('a')
      other.delete_matched(/\A(?:a|\.h.*)\z/)
      cache.delete_matched(/\A(?:b|lo.*)\z/)
      matched = other.read_multi(*EARLY.keys)
      tomorrow = Time.now + 86_400
      Time.stub(:now, tomorrow) { cache.cleanup }
      cleaned = other.read_multi('hour', 'versioned', version: 1)
      cache.clear
      cache.write('new', 1)
      [matched, cleaned, other.read_multi(*EARLY.keys, 'versioned', 'new')]
    end
  end

  # As suites do that know where the cache is.
  def test_a_cache_directory_that_a_test_removes
    compare_with_a_serial_run do |cache, other|
      cache.read('a')
      FileUtils.rm_rf(cache.cache_path)
      cache.write('new', 1)
      other.read_multi(*EARLY.keys, 'new')
    end
  end

  # The cache of a developer may be large.
  def test_entries_from_before_the_workers_are_not_copied
    results = in_project do
      cache = store('file')
      cache.write_multi((1..50).to_h { |number| ["entry#{number}", number] })
      run_workers do
        found = cache.read('entry7')
        cache.delete_matched(/entry1/)
        cache.cleanup
        copies = Dir["#{cache.cache_path}/**/*"].select { |path| File.file?(path) }
        [found, cache.read('entry10'), cache.read('entry20'), copies]
      end
    end

    assert_equal([[7, nil, 20, []]], results.values.uniq)
  end

  # One that comes with an image, say, and belongs to somebody else.
  def test_a_cache_directory_that_cannot_be_written_to
    results = in_project do
      cache = store('file')
      cache.write('a', 1)
      File.chmod(0o500, 'cache')
      run_workers { [cache.read('a'), cache.read('none')] }.values.uniq
    ensure
      File.chmod(0o700, 'cache')
    end

    assert_equal([[1, nil]], results)
  end

  # `Rails.cache` and that of a library, say. On the same server, whatever they call it by.
  def test_two_stores_on_one_memcached
    results = in_project do
      stores = Array.new(2) { store('memcached') }
      run_workers do
        stores.first.write('x', Process.pid)
        sleep 0.05 # while the others do the same
        seen = stores.last.read('x') == Process.pid
        stores.last.clear
        [seen, stores.map { |cache| cache.read('x') }]
      end
    end

    assert_equal([[true, [nil, nil]]], results.values.uniq)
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

  private

  # Whatever the block does to them, each worker gets the answers that a serial run gets, and leaves
  # the entries as they were.
  def compare_with_a_serial_run
    serial = in_project { yield(*early_stores) }
    workers, left = in_project do
      stores = early_stores
      [run_workers { yield(*stores) }, stores.last.read_multi(*EARLY.keys)]
    end

    assert_equal([serial], workers.values.uniq)
    assert_equal(EARLY, left)
  end
end
