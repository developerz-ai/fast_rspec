# frozen_string_literal: true

require 'test_helper'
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
      File.write(path, "garbage\n", mode: 'a')

      assert_in_delta(1.25, FastRspec::Runner::RuntimeLog.new(path)['spec/a_spec.rb[1]'])
    end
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
