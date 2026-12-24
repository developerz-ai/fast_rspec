# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'

# What the runtime log learns about classes that no worker process runs.
class MinitestMeasuredTimesTest < Minitest::Test
  # A plain class and one that Minitest's threads run, 0.1 s each.
  CLASSES = <<~RUBY
    class Plain < Minitest::Test; 2.times { |n| define_method("test_\#{n}") { sleep 0.05 } }; end
    class Threaded < Minitest::Test
      parallelize_me!
      2.times { |n| define_method("test_\#{n}") { sleep 0.05 } }
    end
    Minitest.after_run { Dir.glob('tmp/fast_rspec/*') { |file| puts "in \#{file}", File.readlines(file).grep(/suite.rb/) } }
  RUBY

  # Nobody has asked for a number of workers.
  UNFORCED = { 'FAST_RSPEC_WORKERS' => nil, 'TEST_ENV_NUMBER' => nil, 'PARALLEL_TEST_GROUPS' => nil }.freeze

  # A log by which the suite is not worth workers, for a run that may have two.
  def log(times)
    lines = times.map { |name, seconds| "#{seconds}\t2\t-\tsuite.rb\t#{name}\n" }
    "FastRspec.configuration.limit_workers(2)\nrequire 'fileutils'\nFileUtils.mkdir_p('tmp/fast_rspec')\n" \
      "File.write('tmp/fast_rspec/runtime.log', #{lines.join.inspect})\n"
  end

  # That the log, and there is no other, has a tenth of a second or more for each class in the end.
  def assert_measured(run, file)
    times = %w[Plain Threaded].map { |name| run.out[/^([\d.]+)\t2\t-\tsuite.rb\t#{name}$/, 1].to_f }

    assert_match(%r{^in tmp/fast_rspec/#{file}$}, run.out)
    assert_operator times.min, :>=, 0.09, run.out
  end

  # The threads have not begun when the class has run.
  def test_a_serial_run_does_not_take_a_class_that_waits_for_threads_for_quick
    run = MinitestRuns.suite(log('Plain' => 0.0001, 'Threaded' => 0.1) + CLASSES, workers: 2, env: UNFORCED)

    assert_measured(run, 'runtime.log')
    refute_includes run.out, 'worker'
  end

  # As Rails' does once `parallelize` has made every class one of these.
  def test_an_executor_without_threads_does_not_keep_a_class_waiting
    executor = <<~RUBY
      class Executor
        def size = 2
        def start = nil
        def shutdown = nil
        def run_suites(...) = Minitest::Parallel::PoolExecutor.new(2).run_suites(...)
        def <<((klass, name, reporter)) = reporter.record(Minitest.run_one_method(klass, name))
      end
      Minitest.parallel_executor = Executor.new
    RUBY
    code = executor + log('Plain' => 0.0001, 'Threaded' => 0.0001) + CLASSES

    assert_measured(MinitestRuns.suite(code, workers: 2, env: UNFORCED), 'runtime.log')
  end

  def test_classes_that_run_alone_after_the_threads_are_measured_like_the_others
    code = "Dir.mkdir('tmp')\n#{CLASSES}"

    assert_measured(MinitestRuns.suite(code, workers: 2, pool: 'thread'), 'runtime.log')
  end

  # The timings of a divided suite have to come from its parts. On a single core Minitest has no executor.
  def test_a_part_with_one_worker_is_measured_too
    code = "Dir.mkdir('tmp')\n#{CLASSES}"
    ['', "Minitest.parallel_executor = nil\n"].each do |setup|
      run = MinitestRuns.suite(setup + code, workers: 0, env: { 'FAST_RSPEC_PARTITION' => '1/1' })

      assert_measured(run, 'partition-1-of-1.log')
    end
  end

  # As in two files that both say `describe Invoice`.
  def test_classes_with_the_same_name_are_measured_each_by_itself
    same = "describe('Same') { it('waits') { sleep 0.1 } }\ndescribe('Same') { it('waits') {} }"
    run = MinitestRuns.suite("Dir.mkdir('tmp')\n#{CLASSES}\n#{same}", env: { 'FAST_RSPEC_PARTITION' => '1/1' })
    times = run.out.scan(/^([\d.]+)\t1\t-\tsuite.rb\t(Same.*)$/).to_h { |time, name| [name, time.to_f.round(1)] }

    assert_equal({ 'Same' => 0.1, 'Same~2' => 0.0 }, times, run.out)
  end

  def test_a_part_with_some_tests_only_says_nothing_about_their_classes
    code = "Dir.mkdir('tmp')\n#{CLASSES}"
    run = MinitestRuns.suite(code, '-n', 'test_0', workers: 0, env: { 'FAST_RSPEC_PARTITION' => '1/1' })

    refute_includes run.out, 'suite.rb'
  end
end
