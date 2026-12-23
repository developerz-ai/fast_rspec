# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'timeout'
require_relative 'redis_helper'

# The keys of a run that is under way are safe, whatever time it is, and however long it takes.
class RedisTimeTest < Minitest::Test
  include RedisHelper

  RSPEC = File.expand_path('../../../exe/rspec', __dir__)
  TWO_DAYS = 172_800

  HELPER = <<~RUBY
    require 'redis'
    require 'active_support'
    require 'active_support/time'
    require 'active_support/testing/time_helpers'
    RSpec.configure { |config| config.include ActiveSupport::Testing::TimeHelpers }

    def wait_for(files, count) = Timeout.timeout(30) { sleep 0.01 until Dir[files].size >= count }
  RUBY

  # A worker for each group. Whoever comes to the database last looks for the keys of dead workers.
  GROUP = <<~RUBY
    require_relative 'helper'
    RSpec.describe('%<name>s') do
      it('keeps what it has') do
        File.write('here %<name>s', '')
        wait_for('here*', 3)
        wait_for('set*', %<others>d)
        redis = Redis.new
        %<at>s { redis.set('cart', '%<name>s') }
        File.write('set %<name>s', '')
        wait_for('set*', 3)
        expect(redis.get('cart')).to eq('%<name>s')
      end
    end
  RUBY

  NOW = 'tap'
  # The time that the first of three has, how many it lets go before it, and how many wait for it.
  { forward: ['travel_to(2.years.from_now)', 2, 0], back: ['travel_to(Time.utc(2020))', 0, 1] }
    .each do |direction, (time, before, after)|
    define_method(:"test_travelling_in_time_#{direction}") do
      output, left = with_redis do
        Dir.mkdir('spec')
        File.write('spec/helper.rb', HELPER)
        { 'traveller' => [time, before], 'one' => [NOW, after], 'other' => [NOW, after] }.each do |name, (at, others)|
          File.write("spec/#{name}_spec.rb", format(GROUP, name: name, at: at, others: others))
        end
        output = Open3.capture2e({ 'FAST_RSPEC_WORKERS' => '3' }, RbConfig.ruby, RSPEC, 'spec').first
        [output, contents]
      end

      assert_match(/^3 examples, 0 failures$/, output)
      refute_match(/Failed with other tests around/, output)
      assert_equal({ 0 => ['mine'] }, left)
    end
  end

  # Makes everybody's entries look as old as this.
  def age(seconds)
    aside do |redis|
      redis.zrange('fast_rspec:namespaces', 0, -1).each do |prefix|
        redis.zincrby('fast_rspec:namespaces', -seconds, prefix)
      end
    end
  end

  def wait_for(files, count = 1) = Timeout.timeout(20) { sleep 0.01 until Dir[files].size >= count }

  # Runs workers that have a key each, then the block, then lets them look for their keys.
  def beside_a_run(during = ->(_) {})
    with_redis do |redis|
      reader, writer = IO.pipe
      run = fork do
        work = lambda do |_|
          redis.set('kept', 1)
          writer.puts('set')
          wait_for('go on')
          during.call(redis)
        end
        writer.puts(run_workers(workers: 2, units: 2, work: work) { redis.get('kept') }.values.inspect)
        exit!(0)
      end
      await(reader, 2)
      yield(redis)
      await(reader, 1).first
    ensure
      Process.wait(run)
    end
  end

  # Somebody has stopped them in a debugger and gone home, or the server's clock was wrong and is not
  # any more.
  def test_workers_that_have_done_nothing_since_the_day_before_yesterday
    kept = beside_a_run do |redis|
      age(TWO_DAYS)
      run_workers { redis.set('x', 1) }
      FileUtils.touch('go on')
    end

    assert_equal('["1", "1"]', kept)
  end

  # Their connections alone would not save them: the server closes those that are idle.
  def test_a_run_that_takes_longer_than_a_day
    during = lambda do |redis|
      hasten_renewal
      Process.define_singleton_method(:clock_gettime) { |*| 0.0 } # which must not keep it from noticing
      redis.get('kept')
      FileUtils.touch("renewed#{Process.pid}")
      wait_for('end')
    end
    kept = beside_a_run(during) do |redis|
      age(TWO_DAYS)
      aside { |other| other.client(:kill, 'TYPE', 'normal') }
      FileUtils.touch('go on')
      wait_for('renewed*', 2)
      aside { |other| other.client(:kill, 'TYPE', 'normal') }
      run_workers { redis.set('x', 1) }
      FileUtils.touch('end')
    end

    assert_equal('["1", "1"]', kept)
  end

  # After a millisecond instead of ten minutes.
  def hasten_renewal
    namespace = FastRspec::Isolation::Redis::Namespace
    namespace.send(:remove_const, :RENEWAL)
    namespace.const_set(:RENEWAL, 0.001)
  end
end
