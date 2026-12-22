# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../rspec_core/support/command'

# A run that ends before its time leaves nothing behind: CI systems cancel a job with a SIGTERM and
# kill what is left 5 to 10 s later.
class EarlyEndTest < Minitest::Test
  include PoolFixtures
  include RSpecCore::Command

  Hooks = FastRspec::Runner::Hooks
  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  # The example in each worker is cut off, as upstream's is, and not waited for.
  SUITE = <<~RUBY
    RSpec.configure do |config|
      config.before(:suite) { File.write("server.\#{Process.pid}", '') }
      config.after(:suite) { File.delete("server.\#{Process.pid}") }
    end
    at_exit { File.write("exit.\#{Process.pid}", '') }
    2.times do |i|
      RSpec.describe("g\#{i}") do
        after { File.write("after\#{i}", '') }
        it('a') { File.write("up\#{i}", ''); sleep 60 }
      end
    end
  RUBY

  def test_sigterm_runs_the_hooks_of_the_suite_in_every_worker
    skip 'the JVM handles this signal itself' if RUBY_ENGINE == 'jruby'

    POOLS.each do |pool|
      with_specs('a_spec.rb' => SUITE) do |dir|
        status, seconds = terminated(dir, pool)

        assert_equal Signal.list['TERM'], status.termsig, pool
        assert_equal %w[after0 after1], Dir.children(dir).grep(/^server|^after/).sort, pool
        assert_operator seconds, :<, FastRspec::Runner::Supervisor::LAST_SECONDS, pool
      end
    end
  end

  # Any exception in the parent ends the run the same way. A worker that ignores it is killed, and one
  # may be ended by a test on its way out: then it is for the parent to clean up.
  def test_workers_leave_when_the_parent_fails
    skip unless FORK

    with_events do |dir, lost|
      error = assert_raises(RuntimeError) { run_pool(workers(4), obstinate_driver(dir)) }
      killed = %w[ignores exits].map { |name| File.read(File.join(dir, name)) }

      assert_equal 'broken formatter', error.message
      assert_equal [killed.sort, %w[0 1 2 3] - killed], [lost.map(&:to_s).sort, Dir.children(dir).grep(/^\d/).sort]
    end
  end

  def test_the_parent_hears_of_workers_that_die_on_their_own
    skip unless FORK

    with_events do |dir, lost|
      run_pool(workers(2), Driver.new([1, 2]) { |n| sleep 0.2 if n == 2 })

      assert_equal [%w[0 1], []], [Dir.children(dir).sort, lost]

      run_pool(workers(2), Driver.new([1, 2]) { |n| n == 1 ? exit!(3) : sleep(0.2) })

      assert_equal [2, 0], [lost.size, lost.last] # its second run, too, which is always in worker 0
    end
  end

  # The parent has every worker leave once one could not start. That one is in its exit handlers by then,
  # and has nothing to add to what it said.
  def test_a_worker_that_does_not_start
    skip unless FORK

    result = run_spec(<<~RUBY, env: { 'FAST_RSPEC_WORKERS' => '2' })
      FastRspec::Runner::Hooks.on(:worker_boot, :test) { at_exit { sleep 0.5 } && raise('no database') }
      FastRspec::Runner::Hooks.on(:worker_lost, :test) { |id| puts "lost \#{id}" }
      2.times { |i| RSpec.describe(i.to_s) { it('a') {} } }
    RUBY

    assert_includes result.out, 'no database'
    assert_includes result.out, 'lost 0'
    assert_equal '', result.err
  end

  # Suites that test signal handling send these to themselves, and to processes they fork.
  def test_signals_a_test_sends_are_its_own_business
    skip unless FORK

    driver = Driver.new([1, 2]) do |n|
      child = fork { sleep }
      Process.kill('TERM', child)
      status = Process.wait2(child).last
      [status.termsig, (Process.kill('TERM', Process.pid) && sleep if n == 1)]
    rescue SignalException => e
      e.message
    end

    assert_equal({ 1 => 'SIGTERM', 2 => [Signal.list['TERM'], nil] }, run_pool(workers(2), driver).results.sort.to_h)
  end

  private

  def workers(count) = FastRspec::Runner::ForkPool.new(count)

  # Its first result cannot be reported, and comes when all units are running. The files are named after
  # what units do when they are to leave, and say in which worker.
  def obstinate_driver(dir)
    driver = Driver.new(%w[leaves ignores exits ends]) do |unit|
      trap('INT', 'IGNORE') if unit == 'ignores'
      File.write(File.join(dir, unit), FastRspec::Runner.worker_id)
      unit == 'ends' ? (sleep(0.01) until Dir.children(dir).size == 4) : sleep(60)
    ensure
      exit!(3) if unit == 'exits'
    end
    driver.tap { driver.define_singleton_method(:result) { |*| raise 'broken formatter' } }
  end

  # Yields a directory with a file for each worker that has run its exit hooks, and the ids of those that
  # the parent had to be told of.
  def with_events
    lost = []
    Dir.mktmpdir do |dir|
      Hooks.on(:worker_exit, :early_end) { |id| FileUtils.touch(File.join(dir, id.to_s)) }
      Hooks.on(:worker_lost, :early_end) { |id| lost << id }
      yield dir, lost
    end
  ensure
    %i[worker_exit worker_lost].each { |event| Hooks.off(event, :early_end) }
  end

  # The status of a run that got the signal once both examples were running, and how long it then took.
  def terminated(dir, pool)
    env = ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => pool)
    pid = Process.spawn(env, RbConfig.ruby, EXECUTABLE, 'a_spec.rb', chdir: dir, %i[out err] => File::NULL)
    sleep 0.05 until File.exist?("#{dir}/up0") && File.exist?("#{dir}/up1")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Process.kill('TERM', pid)
    [Process.wait2(pid).last, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
  end
end
