# frozen_string_literal: true

require 'test_helper'
require 'stringio'
require 'tmpdir'

class SchedulerTest < Bootstrap::Test
  Unit = Struct.new(:id, :weight)

  class Driver
    attr_reader :units

    def initialize(units) = @units = units
    def id(unit) = unit.id
    def weight(unit) = unit.weight
  end

  def log(seconds = {})
    FastRspec::Runner::RuntimeLog.new(nil).tap { |log| seconds.each { |id, value| log.record(id, value) } }
  end

  def order(units, log) = FastRspec::Runner::Scheduler.new(Driver.new(units), log).order

  def test_heaviest_first_and_ties_keep_driver_order
    units = [Unit.new('a', 1), Unit.new('b', 3), Unit.new('c', 1)]

    assert_equal [1, 0, 2], order(units, log)
  end

  def test_unknown_units_are_scaled_against_known_ones
    units = [Unit.new('a', 10), Unit.new('b', 40), Unit.new('c', 5)]
    # a ran at 0.1 s per weight, so b is worth 4 s and beats c's recorded 2 s.
    assert_equal [1, 2, 0], order(units, log('a' => 1.0, 'c' => 0.5).tap { |l| l.record('c', 2.0) })
  end

  def test_runtime_log_round_trips_and_ignores_damage
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'fast_rspec', 'runtime.log')
      log = FastRspec::Runner::RuntimeLog.new(path)
      log.record('spec/a_spec.rb[1]', 1.25)
      log.save
      File.binwrite(path, "garbage\n2.0\t\xFF\n", mode: 'a')

      assert_in_delta(1.25, FastRspec::Runner::RuntimeLog.new(path)['spec/a_spec.rb[1]'])
    end
  end

  def test_an_unreadable_runtime_log_is_a_cache_miss
    skip if Process.uid.zero?

    Dir.mktmpdir do |dir|
      path = File.join(dir, 'runtime.log')
      File.write(path, "1.0\ta\n")
      File.chmod(0o000, path)

      assert_nil(silently { FastRspec::Runner::RuntimeLog.new(path)['a'] })
    end
  end

  def test_a_damaged_row_is_skipped_whatever_the_internal_encoding
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'runtime.log')
      File.binwrite(path, "1.5\t\xFF\n2.5\tb\n")
      code = 'p FastRspec::Runner::RuntimeLog.new(ARGV[0])["b"]'
      lib = File.expand_path('../../../lib', __dir__)
      ruby = [RbConfig.ruby, '-E', 'UTF-8:US-ASCII', "-I#{lib}", '-rfast_rspec', '-e', code, path]
      # Without `bundle exec`'s variables: bundler itself cannot start under this encoding.
      output = IO.popen({ 'RUBYOPT' => nil, 'BUNDLER_SETUP' => nil }, ruby, &:read)

      assert_equal "2.5\n", output
    end
  end

  def test_the_log_keeps_the_newest_entries
    limit = FastRspec::Runner::RuntimeLog::LIMIT
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'runtime.log')
      File.write(path, (1..limit).map { |n| "1.0\told#{n}\n" }.join)
      log = FastRspec::Runner::RuntimeLog.new(path)
      log.record('new', 2.0)
      log.save

      assert_equal limit, File.foreach(path).count
      assert_equal "2.0000\tnew\n", File.foreach(path).to_a.last
    end
  end

  def silently
    stderr = $stderr
    $stderr = StringIO.new
    yield
  ensure
    $stderr = stderr
  end

  def test_no_tmp_directory_means_no_log_file
    Dir.mktmpdir do |dir|
      log = FastRspec::Runner::RuntimeLog.default(dir)
      log.record('a', 1.0)
      log.save

      assert_equal [], Dir.children(dir)
    end
  end
end
