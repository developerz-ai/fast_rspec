# frozen_string_literal: true

require_relative 'support/pools'
require_relative '../minitest/support/runs'
require_relative '../rspec_core/support/command'

# What is said about a test that does not come to an end.
class LookoutTest < Minitest::Test
  include RSpecCore::Command

  Runner = FastRspec::Runner
  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  # Sooner than in real life. A test that hangs goes on once it finds its backtrace in the output, which
  # therefore cannot have waited for it.
  HANGING = <<~RUBY
    FastRspec::Runner::Lookout.send(:remove_const, :AFTER)
    FastRspec::Runner::Lookout::AFTER = [0.3, 0.6]
    def wait_for(what)
      200.times { File.read('err').include?(what) ? return : sleep(0.05) }
      raise "nothing about \#{what}"
    end
    def wait_for_trace(test) = wait_for("\#{test}. This is no failure, the run goes on. It is at")
  RUBY

  RSPEC = <<~RUBY.freeze
    #{HANGING}
    RSpec.describe('g0') { it('quick') {}; it('hangs') { wait_for_trace('a_spec.rb[1:2]') } }
    RSpec.describe('g1', exclusive: true) { it('hangs') { wait_for_trace('a_spec.rb[2:1]') } }
    RSpec.describe('g2') { it('quick') {} }
  RUBY

  # The clock stands still for the last of them.
  MINITEST = <<~RUBY.freeze
    require 'minitest/autorun'
    require 'minitest/mock'
    require 'fast_rspec'
    #{HANGING}
    class Beside < Minitest::Test
      parallelize_me!
      def test_hangs = wait_for('in worker 0').then { wait_for_trace('test_hangs') }
    end
    class Alone < Minitest::Test
      def test_hangs_too = Process.stub(:clock_gettime, 1000.0) { wait_for_trace('test_hangs_too') }
    end
  RUBY

  # Whoever has the lock keeps it until its process ends. One that has nothing left to run rests, with its hooks still
  # to come, and would do so for ever.
  def test_a_test_that_waits_for_a_worker_that_rests_goes_on
    skip unless POOLS.include?('fork')

    status, err = run_in_files('a_spec.rb', <<~RUBY, 'fork', EXECUTABLE)
      #{HANGING}
      RSpec.configure { |c| c.after(:suite) {} }
      2.times do |i|
        RSpec.describe("g\#{i}") { it('a') { ($lock = File.new('lock', 'w')).flock(File::LOCK_EX); sleep 0.1 } }
      end
    RUBY

    assert_equal 0, status, err
    assert_match(/has been running for/, err)
  end

  def test_an_example_that_hangs_is_mentioned_and_then_traced
    POOLS.each do |pool|
      status, err = run_in_files('a_spec.rb', RSPEC, pool, EXECUTABLE)

      assert_equal 0, status, err
      notices = err.scan(/^fast_rspec: \S+(\[\d\].*) has been running for \d s in worker \d/).flatten

      # On a busy machine the others may take long enough to be mentioned as well.
      assert_equal({ '[1] (2 tests)' => 1, '[2]' => 1 }, notices.tally.except('[3]'), err)
      assert_traced(err, 'a_spec.rb')
    end
  end

  def test_a_minitest_test_that_hangs_is_mentioned_and_then_traced
    POOLS.each do |pool|
      status, err = run_in_files('a_test.rb', MINITEST, pool)

      assert_equal 0, status, err
      assert_match(/^fast_rspec: Alone has been running for \d s in worker [01]/, err)
      assert_traced(err, 'a_test.rb')
    end
  end

  # Then its handler is not for us to call.
  def test_a_suite_that_uses_the_signal_itself
    skip unless Process.respond_to?(:fork)

    spec = "#{HANGING}\ntrap('URG') { File.write('theirs', '') }\n" \
           "2.times { |i| RSpec.describe(i.to_s) { it { sleep 1.5 if i.zero?; expect(File).not_to exist('theirs') } } }"
    status, err = run_in_files('a_spec.rb', spec, 'fork', EXECUTABLE)

    assert_equal 0, status, err
    assert_equal [1, 0], [err.scan('has been running').size, err.scan('still running').size]
  end

  # Nothing tells us, so it is called: once, and nobody waits for the answer. A thread in each worker that listens
  # for the question would do away with that, and with Ruby's error for a test that waits for ever.
  def test_a_test_that_sets_a_handler_for_the_signal_gets_it_once
    skip unless Process.respond_to?(:fork)

    spec = <<~RUBY
      #{HANGING}
      RSpec.describe('a') { it { trap('URG') { File.write('theirs', 'x', mode: 'a') }; sleep 2 } }
      RSpec.describe('b') { it { sleep 2.5; expect(File.read('theirs')).to eq('x') } }
    RUBY
    status, err = run_in_files('a_spec.rb', spec, 'fork', EXECUTABLE)

    assert_equal 0, status, err
    refute_match(/a_spec\.rb\[1\] is still running/, err)
  end

  def test_a_notice_does_not_stick_to_a_row_of_dots
    lookout = Runner::Lookout.new(PoolFixtures::Driver.new([1]), nil)
    out = StringIO.new
    out.print('..')
    lookout.mention(0, 60, 'worker 0', nil, out)
    out.print('.')
    lookout.trace(0, 'worker 0', nil, ['a_test.rb:1'], out)

    assert_equal(%w[.. fast_rspec: . fast_rspec:], out.string.lines.grep_v(/^ /).map { |line| line.split.first })
  end

  def test_what_usually_takes_long_is_not_mentioned_before_it_takes_twice_that
    driver = PoolFixtures::Driver.new([1, 2])
    log = Runner::RuntimeLog.new(nil)
    log.record(driver.group(2), Runner::RuntimeLog::Entry.new(100.0, 1, false, {}))
    lookout = Runner::Lookout.new(driver, Runner::Scheduler.new(driver, log))

    assert_equal([60, 240, Float::INFINITY], Array.new(3) { |said| lookout.due(0, said) })
    assert_equal([200.0, 240, Float::INFINITY], Array.new(3) { |said| lookout.due(1, said) })
  end

  private

  # Each hanging test once, without the frames of the runner.
  def assert_traced(err, file)
    traces = err.split(/^fast_rspec: /).grep(/ still running .* no failure.* It is at$/)

    assert_equal 2, traces.grep(/#{file}:\d+:in \S*wait_for/).size, err
    traces.each { |trace| refute_includes trace, 'fast_rspec/runner/' }
  end

  # The exit status and what went to stderr, which is a file that the tests can read.
  def run_in_files(name, content, pool, *program)
    with_specs(name => content, 'err' => '') do |dir|
      lib = %w[lib/compat lib].map { |path| "-I#{File.join(ROOT, path)}" }
      env = ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => pool, 'FAST_RSPEC_CONFIRM' => '0')
      err = File.join(dir, 'err')
      pid = Process.spawn(env, RbConfig.ruby, *lib, *program, name, chdir: dir, out: File::NULL, err: err)
      [Process.wait2(pid).last.exitstatus, File.read(err)]
    end
  end
end
