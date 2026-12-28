# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../minitest/support/runs'
require_relative '../rspec_core/support/command'

# What tests leave for the end of their process, which in a worker is not that of the run.
class ExitHandlersTest < Minitest::Test
  include PoolFixtures

  # As in a serial run: what a test left for the end happens, once, in the process it ran in.
  def test_exit_handlers_of_tests_run_and_the_parents_do_not
    skip unless FORK

    Dir.mktmpdir do |dir|
      note = ->(name) { File.write(File.join(dir, name), '') }
      parent = Process.pid
      at_exit { note.call('parents') if Process.pid != parent && Dir.exist?(dir) }
      left = fork_run([1, 2]) { |n| at_exit { note.call("unit#{n}") } && Tempfile.new('left').path }

      assert_equal %w[unit1 unit2], Dir.children(dir).sort
      assert_empty(left.results.values.select { |path| File.exist?(path) })
    end
  end

  def test_a_temporary_file_that_could_not_be_made_ends_no_worker
    skip unless FORK

    driver = fork_run([1, 2]) do
      Tempfile.new('none', '/no/such/directory')
    rescue Errno::ENOENT
      Tempfile.new('left').path
    end

    assert_empty driver.crashes
    assert_empty(driver.results.values.select { |path| File.exist?(path) })
  end

  # A hook may make some for the workers, after the run has begun.
  def test_temporary_files_of_the_parent_stay
    skip unless FORK

    kept = []
    Dir.mktmpdir do |dir|
      FastRspec::Runner::Hooks.on(:each_fork, :test) { kept << Tempfile.new('kept', dir) }
      fork_run([1, 2]) { nil }
      FastRspec::Runner::Hooks.off(:each_fork, :test)

      assert_equal [2, 2], [kept.size, Dir.children(dir).size]
      kept.each(&:close!)
    end
  end

  # It may have to quit a browser, say.
  def test_a_worker_that_takes_its_time_to_exit_holds_up_nobody
    skip unless FORK

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    seconds = {}
    driver = Driver.new([1, 2, 3]) { |n| (n == 1 ? at_exit { sleep 3 } : sleep(0.3)) && nil }
    driver.define_singleton_method(:result) do |unit, *|
      seconds[unit] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      nil
    end
    run_pool(FastRspec::Runner::ForkPool.new(3), driver)

    assert_equal [1, 2, 3], seconds.keys.sort
    assert_operator seconds.values.max, :<, 3
  end

  # The driver captures what units print; it no longer collects by the time the process exits.
  def test_what_exit_handlers_print_reaches_the_workers_own_output
    skip unless FORK

    Tempfile.create('out') do |out|
      pid = fork do
        $stdout.reopen(out.path, 'a')
        driver = Driver.new([1]) { at_exit { print 'at exit' } && nil }
        driver.define_singleton_method(:boot) { |id| super(id).tap { $stdout.reopen(File::NULL) } }
        run_pool(FastRspec::Runner::ForkPool.new(1), driver)
        exit!(0)
      end
      Process.wait(pid)

      assert_equal 'at exit', File.read(out.path)
    end
  end

  # In the driver's terms: whether the run fails if it heeds the exit status, and if not.
  ENDS = {
    -> { $stderr.reopen(File::NULL) && raise('cleanup failed') } => [true, false],
    -> { exit 7 } => [true, false],
    -> { exit } => [false, false],
    -> { Process.kill('KILL', Process.pid) && sleep } => [true, true]
  }.freeze

  # All units have been reported by then.
  def test_handlers_that_fail
    skip unless FORK

    ENDS.each do |ending, (heeded, otherwise)|
      assert_equal heeded, crashes_with(ending, true)
      assert_equal otherwise, crashes_with(ending, false)
    end
  end

  private

  def crashes_with(ending, heeds)
    driver = Driver.new([1, 2]) { |n| at_exit(&ending) && nil if n == 1 }
    driver.define_singleton_method(:heeds_exit_status?) { heeds }
    run_pool(FastRspec::Runner::ForkPool.new(2), driver)

    assert_equal [1, 2], driver.results.keys.sort
    driver.crashes.any?
  end
end

# The same of whole runs.
class ExitHandlersCommandTest < Minitest::Test
  include RSpecCore::Command

  # A serial run has the exit status of the handler.
  def test_a_handler_that_fails_fails_an_rspec_run
    ways = { "raise('cleanup failed')" => 1, 'exit(7)' => 0 }.to_a.product(%w[1 2])
    ways.each do |(ending, printed), workers|
      result = run_spec(<<~RUBY, env: { 'FAST_RSPEC_WORKERS' => workers })
        RSpec.describe('a') { it('x') { at_exit { #{ending} } } }
        RSpec.describe('b') { it('y') {} }
      RUBY

      assert_predicate result.status, :positive?
      assert_includes result.out, '2 examples, 0 failures'
      assert_equal printed, result.err.scan('cleanup failed').size
    end
  end

  # There the handler that runs the tests was the first, so it comes last, and sets the status. JRuby goes by the
  # error whatever comes after it, for upstream as well.
  def test_a_handler_that_fails_does_not_fail_a_minitest_run
    code = <<~RUBY
      class A < Minitest::Test; def test_a = at_exit { raise 'cleanup failed' }; end
      class B < Minitest::Test; def test_b = pass; end
    RUBY
    [0, 2].each do |workers|
      run = MinitestRuns.suite(code, workers: workers)

      assert_equal RUBY_ENGINE == 'jruby' ? 1 : 0, run.status.exitstatus
      assert_equal ['2 runs, 1 assertions, 0 failures, 0 errors, 0 skips', 1],
                   [run.totals, run.err.scan('cleanup failed').size]
    end
  end
end
