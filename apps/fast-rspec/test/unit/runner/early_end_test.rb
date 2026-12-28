# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../minitest/support/runs'
require_relative '../rspec_core/support/command'

# A run that ends before its time leaves nothing behind: CI systems cancel a job with a SIGTERM and
# kill what is left 5 to 10 s later.
class EarlyEndTest < Minitest::Test
  include PoolFixtures

  Hooks = FastRspec::Runner::Hooks

  # Seconds. What waits here for somebody else must not wait for good.
  LIMIT = 60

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

  # `timeout` signals the parent and then the whole group, microseconds later. A worker may be anywhere by then. When a
  # terminal is closed, the shell and the system send a SIGHUP each.
  def test_signals_after_the_first_do_not_cut_short_how_workers_leave
    skip unless FORK

    %w[TERM HUP].product([true, false]) do |signal, parent|
      left = leaving_after_sigterm { |run| Process.kill(signal, parent ? run : Process.pid) && sleep(0.1) }

      assert_equal %w[0 1], left, "#{signal} to #{parent ? 'the parent' : 'the worker'}"
    end
  end

  # The worker has gone on by itself then, and what the parent said is not on the wire any more.
  def test_a_signal_after_a_test_that_has_an_interrupt_end_it
    skip unless FORK

    heed = lambda do
      ended = false
      trap('INT') { ended = true }
      sleep 0.01 until ended
    end

    assert_equal(%w[0 1], leaving_after_sigterm(unit: heed) { Process.kill('TERM', Process.pid) && sleep(0.1) })
  end

  # That of the group may be there before the parent has said a word.
  def test_a_sigterm_that_is_ahead_of_the_parent_has_a_worker_leave_all_the_same
    skip unless FORK

    assert_equal %w[0 1], leaving_after_sigterm(boot: ->(up) { FileUtils.touch(up) && terminate && sleep })
    # The first unit is over, and its worker waits for another while the parent reports: it does with `--fail-fast`.
    assert_equal %w[0 1], leaving_after_sigterm(result: ->(worker) { Process.kill('TERM', worker) && sleep })
  end

  # Nor may others that come while the worker waits for that word.
  def test_several_signals_that_are_ahead_of_the_parent
    skip unless FORK

    more = "for s in HUP TERM HUP; do sleep 0.05; kill -$s %d; done; touch '%s'"
    boot = ->(up) { spawn(format(more, Process.pid, up)) && terminate && sleep }

    assert_equal %w[0 1], leaving_after_sigterm(boot: boot)
  end

  # That long and no longer, so a run can always be ended. The interrupt is for those who cannot wait.
  def test_workers_that_do_not_leave_are_waited_for_until_time_is_up_or_an_interrupt_comes
    skip unless FORK

    assert_empty(leaving_after_sigterm(patience: 0.2) { sleep })
    assert_empty(leaving_after_sigterm { |run| Process.kill('INT', run) && sleep })
  end

  # Like somebody who keeps pressing Ctrl-C.
  def test_an_interrupt_does_not_save_workers_from_being_killed
    skip unless FORK

    late = Module.new do
      def signal(name, *)
        Process.kill('INT', Process.pid) if name == 'KILL'
        super
      end
    end

    assert_empty(leaving_after_sigterm(patience: 0.2, supervisor: late) { sleep })
  end

  # Nor where the handler of the pool is back, which raises, and nobody has been told to leave yet.
  def test_an_interrupt_just_before_workers_are_told_to_leave
    skip unless FORK

    late = Module.new do
      def trap(signal, *handler, &)
        super.tap { Process.kill('INT', Process.pid) if handler.any? }
      end
    end

    assert_empty(leaving_after_sigterm(supervisor: late) { sleep })
  end

  # There is no parent then that would lose its patience.
  def test_a_sigterm_ends_a_worker_that_does_not_leave_if_its_parent_is_gone
    skip unless FORK

    left = leaving_after_sigterm do |run, dir|
      FileUtils.touch(File.join(dir, "leaving #{Process.pid}"))
      sleep 0.01 until Dir.children(dir).grep(/^leaving/).size == 2
      Process.kill('KILL', run)
      sleep 0.01 while Process.ppid == run
      at_exit { $stderr.reopen(File::NULL) } # which gets the backtrace
      Process.kill('TERM', Process.pid) && sleep
    end

    assert_empty left
  end

  # It must not get lost where a run is about to end well, with nobody there to be dismissed.
  def test_a_sigterm_counts_when_all_workers_have_left
    skip unless FORK

    late = Module.new { def dismiss(*) = Process.kill('TERM', Process.pid) && super }
    run = -> { run_pool(workers(2, supervisor: late), Driver.new([1, 2]) { nil }) }

    assert_equal 'SIGTERM', assert_raised(SignalException, &run).message
  end

  # Then it is not for the run.
  def test_a_sigterm_for_a_single_worker_on_its_way_out_ends_it
    skip unless FORK

    driver = Driver.new([1, 2]) { nil }
    driver.define_singleton_method(:shutdown) do
      at_exit { $stderr.reopen(File::NULL) } # which gets the backtrace
      Process.kill('TERM', Process.pid) && sleep
    end
    with_patience(0.2) { run_pool(workers(2), driver) }

    assert_match(/died .* while shutting down/, driver.crashes.fetch(nil))
  end

  private

  def terminate = Process.kill('TERM', Process.pid)

  def workers(count, supervisor: Module.new)
    pool = FastRspec::Runner::ForkPool.new(count)
    pool.define_singleton_method(:supervisor_of) { |*args, **options| super(*args, **options).extend(supervisor) }
    pool
  end

  # Which workers get through their shutdown, the block, in a run that is ended while they are busy: with a unit, or
  # with what is given for the start of a worker, or for the parent when the first unit is done. The block gets the
  # process of the run. `Process.ppid` would not do: once that is gone, it is a process of the system's or the user's.
  def leaving_after_sigterm(unit: -> { sleep }, boot: nil, result: nil, patience: 60, supervisor: Module.new, &shutdown)
    Dir.mktmpdir do |dir|
      driver = busy_driver(dir, unit, boot, result)
      pool = workers(2, supervisor: supervisor)
      run = nil
      driver.define_singleton_method(:shutdown) do
        shutdown&.call(run, dir)
        FileUtils.touch(File.join(dir, FastRspec::Runner.worker_id.to_s))
      end
      ended_by_sigterm(-> { Dir.children(dir).size == 2 }) do
        run = Process.pid
        with_patience(patience) { run_pool(pool, driver) }
      end
      Dir.children(dir).grep(/^\d/).sort
    end
  end

  # Leaves a file for each of the two things that are going on.
  def busy_driver(dir, unit, boot, result)
    busy = ->(what) { FileUtils.touch(File.join(dir, "busy with #{what}")) }
    driver = Driver.new(result ? [1, 2, 3] : [1, 2]) do |n|
      busy.call(n) && unit.call if n == 2 || result.nil?
      sleep 0.01 until Dir.children(dir).any?
      Process.pid
    end
    driver.define_singleton_method(:boot) { |id| super(id) && boot&.call(File.join(dir, "busy with #{id}")) }
    result ? reporting(driver) { |worker| busy.call(1) && result.call(worker) } : driver
  end

  # One whose workers wait for the parent's word on their last unit.
  def reporting(driver)
    driver.define_singleton_method(:result) { |_, worker, _slot| yield worker }
    driver.define_singleton_method(:fail_fast?) { true }
    driver
  end

  # Runs the block in a process of its own. Returns when that and all its workers are gone: the signal may come before
  # it has taken note of the last of them. If they do not go, the test fails, and whoever is left is ended.
  def ended_by_sigterm(ready)
    all_gone, held_open = IO.pipe
    pid = fork do
      Process.setpgid(0, 0)
      yield
    rescue SignalException
      exit!(true)
    end
    held_open.close
    Timeout.timeout(LIMIT) do
      sleep 0.01 until (busy = ready.call) || all_gone.wait_readable(0)
      flunk 'the run ended before its workers were busy' unless busy
      Process.kill('TERM', pid)
      all_gone.read
    end
  ensure
    end_group(pid) if pid
  end

  # The process that the group is named after is still there, as nobody has waited for it.
  def end_group(pid)
    Process.kill('KILL', -pid)
    Process.wait(pid)
  end

  def with_patience(seconds)
    supervisor = FastRspec::Runner::Supervisor
    before = supervisor.send(:remove_const, :LAST_SECONDS)
    supervisor.const_set(:LAST_SECONDS, seconds)
    yield
  ensure
    supervisor.send(:remove_const, :LAST_SECONDS)
    supervisor.const_set(:LAST_SECONDS, before)
  end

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

  # One has nothing left to run and waits for the other with its hooks.
  def test_sigterm_runs_the_hooks_of_the_suite_in_a_worker_that_rests
    skip unless POOLS.include?('fork') && RUBY_ENGINE == 'ruby'

    suite = SUITE.sub('sleep 60 }', 'sleep(i.zero? ? 60 : 0) }')
    with_specs('a_spec.rb' => suite) do |dir|
      status, seconds = terminated(dir, 'fork')

      assert_equal Signal.list['TERM'], status.termsig
      assert_equal %w[after0 after1 exit0 exit1], Dir.children(dir).grep(/^server|^after|^exit/).sort
      assert_operator seconds, :<, FastRspec::Runner::Supervisor::LAST_SECONDS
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
    Timeout.timeout(EarlyEndTest::LIMIT) do
      sleep 0.05 until (File.exist?("#{dir}/up0") && File.exist?("#{dir}/up1")) ||
                       (early = Process.wait2(pid, Process::WNOHANG))
    end
    flunk "ended before it was terminated: #{early.last}" if early

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Process.kill('TERM', pid)
    status = Timeout.timeout(EarlyEndTest::LIMIT) { Process.wait2(pid).last }
    [status, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
  rescue Timeout::Error
    Process.kill('KILL', pid)
    raise
  end
end
