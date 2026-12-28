# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

# A parallel run must report what a serial one does.
class SimpleCovWorkerCoverageTest < Minitest::Test
  parallelize_me!

  include CoverageProject

  DRIVER = <<~RUBY
    class Driver
      def initialize(units, &work) = (@units, @work = units, work)
      attr_reader :units
      def id(unit) = unit.to_s
      def group(unit) = FastRspec::Runner::Group.new('suite.rb', unit.to_s)
      def weight(_unit) = 1
      def filtered? = false
      def random_order? = false
      def failed_before?(_unit) = false
      def exclusive?(_unit) = false
      def fail_fast? = false
      def held(_unit, _payload, _soon) = nil
      def boot(_id) = nil
      def test_on(_thread) = nil
      def stop_early = nil
      def assertions = []
      def heeds_exit_status? = true
      def cleans_up_last? = false
      def call(unit, _notes) = (sleep 0.01; @work.call(unit); nil)
      def shutdown = nil
      def result(*) = nil
      def crashed(*) = nil
      def finished(*) = nil
    end

    def run_units(units, &work)
      runner = FastRspec::Runner
      pool = case ENV.fetch('POOL')
             when 'serial' then runner::SerialPool.new
             when 'fork' then runner::ForkPool.new(3)
             when 'thread' then runner::ThreadPool.new(3)
             end
      driver = Driver.new(units, &work)
      pool.run(driver, runner::Scheduler.new(driver, runner::RuntimeLog.new(nil)))
    end
  RUBY

  SUITE = <<~RUBY.freeze
    require 'simplecov'
    SimpleCov.command_name 'suite'
    SimpleCov.start { enable_coverage :branch; enable_coverage :method; minimum_coverage 99 }
    #{DRIVER}
    require 'calculator'
    run_units([1, 2, -3, 4, 5, 6]) { |number| Calculator.new.sign(number) }
  RUBY

  def pools = RUBY_ENGINE == 'ruby' ? %w[fork thread] : %w[thread]

  def coverage(result) = result.resultset.transform_values { |suite| suite['coverage'] }

  # Each run starts without a resultset, so one that stores nothing cannot pass on an earlier one's.
  def in_fresh_project
    in_project do |run, dir|
      yield lambda { |script, env|
        FileUtils.rm_f(File.join(dir, 'coverage/.resultset.json'))
        run.call(script, env)
      }
    end
  end

  # Every hit count, the printed summary, and the threshold, which is enforced once.
  def test_parallel_equals_serial
    in_fresh_project do |run|
      serial = outcome(run.call(SUITE, 'POOL' => 'serial'))

      assert_equal 1, serial[:err].scan('below the expected minimum').size
      pools.each { |pool| assert_equal serial, outcome(run.call(SUITE, 'POOL' => pool)) }
    end
  end

  # Hooks after ours and the reporter may run the project's code in the parent, between forks.
  def test_parent_work_during_the_run_counts_once
    script = SUITE.sub('def result(*) = nil', 'def result(*) = Calculator.new.sign(-1) && nil')
                  .sub('run_units([', "late = proc { Calculator.new.sign(9) }\n" \
                                      "FastRspec::Runner::Hooks.on(:before_fork, :late, &late)\n" \
                                      "late.call unless ENV['POOL'] == 'fork'\nrun_units([")
    in_fresh_project do |run|
      serial = outcome(run.call(script, 'POOL' => 'serial'))

      pools.each { |pool| assert_equal serial, outcome(run.call(script, 'POOL' => pool)) }
    end
  end

  # Workers are only hired when the first results are in, which the parent may have worked on.
  def test_parent_work_before_a_worker_is_hired_counts_once
    script = SUITE.sub('def result(*) = nil', 'def result(*) = Calculator.new.sign(-1) && nil')
                  .sub('sleep 0.01', 'sleep(unit == 1 ? 0.001 : 0.2)')
                  .sub('ForkPool.new(3)', 'ForkPool.new(3, all: false)')
    in_fresh_project do |run|
      serial = outcome(run.call(script, 'POOL' => 'serial'))

      pools.each { |pool| assert_equal serial, outcome(run.call(script, 'POOL' => pool)) }
    end
  end

  # A line that several workers ran is still one that ran.
  def test_oneshot_lines
    skip unless pools.include?('fork')

    script = SUITE.sub('enable_coverage :method;', '').sub('enable_coverage :branch;', 'enable_coverage :oneshot_line;')
    in_fresh_project do |run|
      serial, forked = %w[serial fork].map { |pool| outcome(run.call(script, 'POOL' => pool)) }

      assert_equal [0, 1], serial[:coverage]['suite'].values.first['lines'].compact.uniq.sort
      assert_equal serial, forked
    end
  end

  def outcome(result)
    { coverage: coverage(result), out: result.out, err: result.err, exit: result.status.exitstatus }
  end

  # Each worker that needs the file loads it, so load-time lines count once per worker; what is
  # covered stays the same.
  def test_files_only_workers_load
    script = SUITE.sub("require 'calculator'\n", '').sub('{ |number| ', "{ |number| require 'calculator'; ")
    in_fresh_project do |run|
      hit = lambda do |result|
        [result.status.exitstatus,
         coverage(result)['suite'].transform_values { |file| file['lines'].map { |hits| hits&.positive? } }]
      end
      expected = hit.call(run.call(script, 'POOL' => 'serial'))

      pools.each { |pool| assert_equal expected, hit.call(run.call(script, 'POOL' => pool)) }
    end
  end

  def test_a_dead_worker_is_reported
    skip unless pools.include?('fork')

    in_project do |run|
      script = SUITE.sub('sign(number)', "sign(number); Process.kill('KILL', Process.pid) if number == 1")
      result = run.call(script, 'POOL' => 'fork')

      assert_includes result.err, 'a test worker died before reporting'
      assert_includes result.err, 'Coverage report generated'
    end
  end

  # The documented recipe for Rails' own parallel tests keeps working inside our workers.
  def test_workers_that_store_their_own_result
    skip unless pools.include?('fork')

    script = SUITE.sub('def shutdown = nil', <<~'RUBY')
      def shutdown
        SimpleCov.command_name "worker #{Process.pid}"
        SimpleCov.result
        nil
      end
    RUBY
    in_project do |run|
      result = run.call(script, 'POOL' => 'fork')

      assert_equal [], result.err.scan('died')
      assert_includes result.err, 'Line coverage: 6 / 7'
    end
  end

  # As minitest-parallel_fork's users do it: one name per worker, looked up in the resultset later.
  def test_a_worker_named_through_at_fork_is_stored_under_that_name
    skip unless pools.include?('fork')

    script = SUITE.sub('def boot(_id) = nil', <<~'RUBY')
      def boot(id)
        SimpleCov.at_fork.call("worker-#{id}")
        at_exit { SimpleCov.result }
      end
    RUBY
    in_project do |run|
      result = run.call(script, 'POOL' => 'fork')

      names = result.resultset.keys.grep(/\A[^,]*worker/).sort

      assert_equal (0..2).map { |id| "suite (subprocess: worker-#{id})" }, names
      assert_includes result.err, 'Line coverage: 6 / 7'
    end
  end

  def test_forks_of_a_worker_still_count_as_subprocesses
    skip unless pools.include?('fork')

    in_project do |run|
      script = SUITE.sub('{ enable_coverage :branch;', '{ merge_subprocesses true; enable_coverage :branch;')
                    .sub(/^run_units.*/, <<~RUBY)
                      run_units([1, -1]) { |number| Process.wait(Process.fork { Calculator.new.sign(number) }) }
                    RUBY
      result = run.call(script, 'POOL' => 'fork')

      # Two workers' first child each: one name, and the hits of both.
      assert_equal ['suite', 'suite (subprocess: 1)'], result.resultset.keys.sort
      assert_includes result.err, 'Line coverage: 6 / 7'
    end
  end
end
