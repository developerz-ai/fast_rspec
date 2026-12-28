# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tempfile'
require 'timeout'
require 'tmpdir'

# A scriptable driver and the ways the pool tests run it.
#
# Not for a class whose tests run on threads (`parallelize_me!`, `RSpecCore::Command`) and also start programs.
# Process.spawn makes a pipe of its own and may let other threads run before it is done. A worker forked just
# then inherits the pipe, and spawn waits for the worker to end, which waits for this process: for good.
module PoolFixtures
  class Driver
    # As those of RSpec and Minitest.
    class Assertion < Exception; end # rubocop:disable Lint/InheritException

    attr_reader :units, :results, :crashes, :farewells, :receivers, :threads, :failures

    def initialize(units, &work)
      @units = units
      @work = work
      @results = {}
      @crashes = {}
      @farewells = []
      @failures = []
      @threads = Thread::Queue.new
    end

    def id(unit) = unit.to_s
    def group(unit) = FastRspec::Runner::Group.new('pool_test.rb', unit.to_s)
    def weight(_unit) = 1
    def tests(unit) = [unit.to_s]
    def filtered? = false
    def random_order? = false
    def failed_before?(_unit) = false
    def exclusive?(unit) = unit == :alone
    def fail_fast? = false

    def boot(id)
      @threads << Thread.current
      Thread.current.thread_variable_set(:pool_test_slot, id)
    end

    # Work that returns :failed has the unit fail, and :cut_short that it also has not run to its end.
    def call(unit, notes)
      @work.call(unit).tap do |payload|
        notes.failed! if %i[failed cut_short].include?(payload)
        notes.cut_short! if payload == :cut_short
      end
    end

    def shutdown = [FastRspec::Runner.worker_id, Thread.current.thread_variable_get(:pool_test_slot)]
    def finished(payload, _worker) = @farewells << payload

    def result(unit, payload, _worker)
      (@receivers ||= []) << Thread.current
      @results[unit] = payload
      :stop if payload == :stop
    end

    def crashed(unit, reason, _worker) = @crashes[unit] = reason
    def held(unit, _payload, soon) = (@failures << [unit, soon]) && nil
    def compare(unit, first, second) = [second, second == :failed, ("#{unit} #{first}" unless second == :failed)]
    def interrupted = nil
    def test_on(_thread) = nil
    def stop_early = nil
    def signalled = raise(Interrupt, '')
    def assertions = [Assertion]
    def heeds_exit_status? = true
    def cleans_up_last? = false
  end

  FORK = Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

  # `seconds` is what the runtime log says a unit takes, or a proc that tells for each; `failed` had
  # a failure last time.
  def run_pool(pool, driver, seconds: nil, failed: [], confirm: true, log: FastRspec::Runner::RuntimeLog.new(nil))
    driver.units.each do |unit|
      time = seconds.respond_to?(:call) ? seconds.call(unit) : seconds
      entry = FastRspec::Runner::RuntimeLog::Entry.new(time, 1, failed.include?(unit), {})
      log.record(driver.group(unit), entry) if time
    end
    pool.run(driver, FastRspec::Runner::Scheduler.new(driver, log, confirm: confirm))
    driver
  end

  # With a `shutdown` that waits until no unit runs.
  def cleaning_up(units, &)
    Driver.new(units, &).tap { |driver| driver.define_singleton_method(:cleans_up_last?) { true } }
  end

  # What each worker has run, in its order, for units that return something of their worker.
  def shares(driver) = driver.results.keys.group_by { |unit| driver.results[unit] }.values

  def pools
    list = [FastRspec::Runner::SerialPool.new, FastRspec::Runner::ThreadPool.new(3)]
    list << FastRspec::Runner::ForkPool.new(3) if FORK
    list
  end

  # Two, but only once a unit runs, maybe in another process: before the pool has its handler
  # they would end the test run.
  def signals_once_running(driver)
    running, started_unit = IO.pipe
    announce = Module.new { define_method(:call) { |*args| started_unit.syswrite('.') && super(*args) } }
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

  def fork_run(units, confirm: true, &)
    run_pool(FastRspec::Runner::ForkPool.new(2), Driver.new(units, &), confirm: confirm)
  end

  def run_with_one_crash(**)
    with_attempts do |attempt|
      fork_run([1, 2], **) do |n|
        exit!(9) if n == 2 && attempt.call == 1
        n
      end
    end
  end

  # The number of workers that were started meanwhile.
  def forks
    count = 0
    FastRspec::Runner::Hooks.on(:each_fork, :test) { count += 1 }
    yield
    count
  ensure
    FastRspec::Runner::Hooks.off(:each_fork, :test)
  end

  # Counts across processes: each call appends a byte and returns the new total.
  def with_attempts
    Tempfile.create('attempts') do |file|
      yield -> { File.open(file.path, 'a') { |io| io.write('.') && io.flush && io.size } }
    end
  end
end
