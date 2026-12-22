# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tempfile'
require 'timeout'
require 'tmpdir'

# A scriptable driver and the ways the pool tests run it.
module PoolFixtures
  class Driver
    attr_reader :units, :results, :crashes, :farewells, :receivers, :threads

    def initialize(units, &work)
      @units = units
      @work = work
      @results = {}
      @crashes = {}
      @farewells = []
      @threads = Thread::Queue.new
    end

    def id(unit) = unit.to_s
    def weight(_unit) = 1
    def exclusive?(unit) = unit == :alone

    def boot(id)
      @threads << Thread.current
      Thread.current.thread_variable_set(:pool_test_slot, id)
    end

    def call(unit) = @work.call(unit)
    def shutdown = [FastRspec::Runner.worker_id, Thread.current.thread_variable_get(:pool_test_slot)]
    def finished(payload, _worker) = @farewells << payload

    def result(unit, payload, _worker)
      (@receivers ||= []) << Thread.current
      @results[unit] = payload
      :stop if payload == :stop
    end

    def crashed(unit, reason, _worker) = @crashes[unit] = reason
  end

  FORK = Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

  def run_pool(pool, driver)
    log = FastRspec::Runner::RuntimeLog.new(nil)
    pool.run(driver, FastRspec::Runner::Scheduler.new(driver, log))
    driver
  end

  def pools
    list = [FastRspec::Runner::SerialPool.new, FastRspec::Runner::ThreadPool.new(3)]
    list << FastRspec::Runner::ForkPool.new(3) if FORK
    list
  end

  # Two, but only once a unit runs, maybe in another process: before the pool has its handler
  # they would end the test run.
  def signals_once_running(driver)
    running, started_unit = IO.pipe
    announce = Module.new { define_method(:call) { |unit| started_unit.syswrite('.') && super(unit) } }
    driver.singleton_class.prepend(announce)
    Thread.new do
      running.readpartial(1)
      2.times { sleep(0.4) && Process.kill('INT', Process.pid) }
    end
  end

  def interrupted_twice(pool, driver)
    signals = signals_once_running(driver)

    assert_raised(Interrupt) { Timeout.timeout(10) { run_pool(pool, driver) } }
    signals.join
    workers = Array.new(driver.threads.size) { driver.threads.pop } - [Thread.current]

    assert_equal [], workers.select(&:alive?)
  end

  def assert_raised(error)
    yield
    raise Minitest::Assertion, "expected #{error}"
  rescue error => e
    e
  end

  def fork_run(units, &) = run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new(units, &))

  def run_with_one_crash
    with_attempts do |attempt|
      fork_run([1, 2]) do |n|
        exit!(9) if n == 2 && attempt.call == 1
        n
      end
    end
  end

  # Counts across processes: each call appends a byte and returns the new total.
  def with_attempts
    Tempfile.create('attempts') do |file|
      yield -> { File.open(file.path, 'a') { |io| io.write('.') && io.flush && io.size } }
    end
  end
end
