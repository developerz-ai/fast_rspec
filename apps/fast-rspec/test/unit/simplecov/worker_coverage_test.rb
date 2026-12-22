# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

# A parallel run must report what a serial one does.
class SimpleCovWorkerCoverageTest < Minitest::Test
  include CoverageProject

  DRIVER = <<~RUBY
    class Driver
      def initialize(units, &work) = (@units, @work = units, work)
      attr_reader :units
      def id(unit) = unit.to_s
      def weight(_unit) = 1
      def exclusive?(_unit) = false
      def boot(_id) = nil
      def call(unit) = (sleep 0.01; @work.call(unit); nil)
      def shutdown = nil
      def result(*) = nil
      def crashed(*) = nil
      def finished(*) = nil
    end

    def run_units(units, &work)
      pool = { 'serial' => ['SerialPool'], 'fork' => ['ForkPool', 3], 'thread' => ['ThreadPool', 3] }.fetch(ENV.fetch('POOL'))
      name, *size = pool
      driver = Driver.new(units, &work)
      log = FastRspec::Runner::RuntimeLog.new(nil)
      FastRspec::Runner.const_get(name).new(*size).run(driver, FastRspec::Runner::Scheduler.new(driver, log))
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
      assert_includes result.out, 'Coverage report generated'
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
      assert_includes result.out, '6 / 7 LOC'
    end
  end

  def test_forks_of_a_worker_still_count_as_subprocesses
    skip unless pools.include?('fork')

    in_project do |run|
      script = SUITE.sub('{ enable_coverage :branch;', '{ enable_for_subprocesses true; enable_coverage :branch;')
                    .sub(/^run_units.*/, <<~RUBY)
                      run_units([1, -1]) { |number| Process.wait(Process.fork { Calculator.new.sign(number) }) }
                    RUBY
      result = run.call(script, 'POOL' => 'fork')

      assert_equal 3, result.resultset.size
      assert_includes result.out, '6 / 7 LOC'
    end
  end
end
