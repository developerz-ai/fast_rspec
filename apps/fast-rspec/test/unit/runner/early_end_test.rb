# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../minitest/support/runs'
require_relative '../rspec_core/support/command'

# A run that ends before its time leaves nothing behind: CI systems cancel a job with a SIGTERM and
# kill what is left 5 to 10 s later.
class EarlyEndTest < Minitest::Test
  include PoolFixtures

  Hooks = FastRspec::Runner::Hooks

  # Any exception in the parent ends the run the same way. A worker that ignores it is killed, and one
  # may be ended by a test on its way out: then it is for the parent to clean up.
  def test_workers_leave_when_the_parent_fails
    skip unless FORK

    with_events do |dir, lost|
      error = assert_raises(RuntimeError) { run_pool(workers(5), obstinate_driver(dir)) }
      killed = %w[ignores exits].map { |name| File.read(File.join(dir, name)) }
      cut_off = File.read(File.join(dir, 'slams'))

      assert_equal 'broken formatter', error.message
      assert_equal [[*killed, cut_off].sort, %w[0 1 2 3 4] - killed],
                   [lost.map(&:to_s).sort, Dir.children(dir).grep(/^\d/).sort]
    end
  end

  # The pool may be used again, and would hand what is open to the next workers.
  def test_a_run_that_ends_before_its_time_closes_its_sockets
    skip unless FORK

    pool = workers(2)
    driver = Driver.new([1, 2]) { |n| sleep(60) if n == 2 }
    driver.define_singleton_method(:result) { |*| raise 'broken formatter' }
    with_events do
      Hooks.on(:worker_lost, :early_end) { raise 'broken hook' }
      assert_raises(RuntimeError) { run_pool(pool, driver) }
    end

    assert_equal [true, true], pool.instance_variable_get(:@parents).map(&:closed?)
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

  # What cleans up after a worker are exit handlers, too, and come after those of the tests.
  def test_the_parent_hears_of_workers_that_do_not_get_through_their_exit_handlers
    skip unless FORK

    [-> { exit!(true) }, -> { Process.kill('KILL', Process.pid) && sleep }].each do |ending|
      with_events do |_dir, lost|
        driver = Driver.new([1, 2]) { |n| n == 1 ? at_exit(&ending) && FastRspec::Runner.worker_id : sleep(0.2) }
        run_pool(workers(2), driver)

        assert_equal [driver.results[1]], lost
      end
    end
  end

  private

  def workers(count) = FastRspec::Runner::ForkPool.new(count)

  # Its first result cannot be reported, and comes when all units are running. The files are named after
  # what units do when they are to leave, and say in which worker.
  def obstinate_driver(dir)
    driver = Driver.new(%w[leaves ignores exits slams ends]) do |unit|
      trap('INT', 'IGNORE') if unit == 'ignores'
      at_exit { exit!(true) } if unit == 'slams'
      File.write(File.join(dir, unit), FastRspec::Runner.worker_id)
      unit == 'ends' ? (sleep(0.01) until Dir.children(dir).size == 5) : sleep(60)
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
end

# The same of whole runs.
class EarlyEndCommandTest < Minitest::Test
  include RSpecCore::Command

  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  # The example in each worker is cut off, as upstream's is, and not waited for.
  SUITE = <<~RUBY
    RSpec.configure do |config|
      config.before(:suite) { File.write("server.\#{Process.pid}", '') }
      config.after(:suite) { File.delete("server.\#{Process.pid}") }
    end
    2.times do |i|
      RSpec.describe("g\#{i}") do
        after { File.write("after\#{i}", '') }
        it('a') { at_exit { File.write("exit\#{i}", '') }; File.write("up\#{i}", ''); sleep 60 }
      end
    end
  RUBY

  def test_sigterm_runs_the_hooks_of_the_suite_in_every_worker
    skip 'this Ruby ends without running an `ensure` or `at_exit`' unless RUBY_ENGINE == 'ruby'

    POOLS.each do |pool|
      with_specs('a_spec.rb' => SUITE) do |dir|
        status, seconds = terminated(dir, pool)

        assert_equal Signal.list['TERM'], status.termsig, pool
        assert_equal %w[after0 after1 exit0 exit1], Dir.children(dir).grep(/^server|^after|^exit/).sort, pool
        assert_operator seconds, :<, FastRspec::Runner::Supervisor::LAST_SECONDS, pool
      end
    end
  end

  # As upstream: it is not for the test that happens to run.
  def test_sigterm_ends_a_minitest_class_that_runs_alone_on_threads
    skip 'this Ruby ends without running an `ensure`' unless RUBY_ENGINE == 'ruby'

    run = MinitestRuns.suite(<<~RUBY, workers: 2, pool: 'thread')
      class A < Minitest::Test
        def self.run_order = :alpha
        def test_1 = Process.kill('TERM', Process.pid) && sleep(30)
        def test_2 = puts('went on')
      end
      class B < Minitest::Test; def test_b = pass; end
    RUBY

    assert_equal [false, '', false], [run.status.success?, run.totals.to_s, run.out.include?('went on')]
  end

  # The parent has every worker leave once one could not start. That one is in its exit handlers by then,
  # and has nothing to add to what it said, even if it is slow to get there.
  def test_a_worker_that_does_not_start
    skip unless Process.respond_to?(:fork)

    result = run_spec(<<~RUBY, env: { 'FAST_RSPEC_WORKERS' => '2' })
      slow = Module.new { def send_message(message) = super.tap { sleep 0.2 if message.first == :fatal } }
      FastRspec::Runner::Wire.prepend(slow)
      FastRspec::Runner::Hooks.on(:worker_boot, :test) { at_exit { sleep 0.5 } && raise('no database') }
      FastRspec::Runner::Hooks.on(:worker_lost, :test) { |id| puts "lost \#{id}" }
      2.times { |i| RSpec.describe(i.to_s) { it('a') {} } }
    RUBY

    assert_match(/worker \d failed to start: RuntimeError: no database/, result.out)
    assert_includes result.out, "lost #{result.out[/worker (\d) failed/, 1]}"
    assert_equal '', result.err
  end

  private

  # The status of a run that got the signal once both examples were running, and how long it then took.
  def terminated(dir, pool)
    env = ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => pool)
    pid = Process.spawn(env, RbConfig.ruby, EXECUTABLE, 'a_spec.rb', chdir: dir, %i[out err] => File::NULL)
    early = nil
    sleep 0.05 until (File.exist?("#{dir}/up0") && File.exist?("#{dir}/up1")) ||
                     (early = Process.wait2(pid, Process::WNOHANG))
    flunk "ended before it was terminated: #{early.last}" if early

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Process.kill('TERM', pid)
    [Process.wait2(pid).last, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
  end
end
