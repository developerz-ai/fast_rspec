# frozen_string_literal: true

require_relative 'support/runs'

# What failed in a parallel run runs again, alone, and that result counts.
class MinitestConfirmationTest < Minitest::Test
  include MinitestRuns::Assertions

  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  # True only for the first process or thread that asks for this name.
  FIRST = <<~RUBY
    def first?(name)
      Dir.mkdir(name.to_s) && true
    rescue Errno::EEXIST
      false
    end
    def suite(name, &) = Object.const_set(name, Class.new(Minitest::Test) { parallelize_me! unless ENV['PLAIN']; class_eval(&) })
  RUBY

  # Two classes with one file between them.
  SHARING = <<~RUBY.freeze
    #{FIRST}
    %w[A B].each do |name|
      suite(name) do
        def test_file
          File.open('shared', File::CREAT | File::EXCL).close
          sleep 0.5
          File.delete('shared')
          pass
        end
      end
    end
    suite('C') { def test_c = pass }
  RUBY

  def test_classes_that_get_in_each_others_way_pass_and_are_named # rubocop:disable Minitest/MultipleAssertions
    each_pool(SHARING) do |run|
      heading, name, reasons, *command = run.out[/^Failed with.*/m].lines

      assert_equal '3 runs, 3 assertions, 0 failures, 0 errors, 0 skips', run.totals
      assert_match(/\A  [AB]: test_file in suite.rb, Errno::EEXIST: /, name)
      assert_equal ["Failed with other tests around, passed alone:\n", true], [heading, reasons.include?('WORKERS=1')]
      assert_match(/\A(?:The command .*\nReproduce: .*\n)?\z/, command.join)
    end
  end

  # The bytes are those of a file that a test has read.
  def test_a_long_name_leaves_room_for_the_message_whatever_its_encoding
    code = <<~RUBY
      #{FIRST}
      suite('A') { define_method('test_' + ('größe_' * 40)) { first?(1) ? raise("k\\xFFaputt".b) : pass } }
      suite('B') { def test_b = pass }
    RUBY
    each_pool(code) do |run|
      assert_equal '2 runs, 2 assertions, 0 failures, 0 errors, 0 skips', run.totals
      assert_includes run.out, "test_#{'größe_' * 40} in suite.rb, RuntimeError: k\uFFFDaputt\n"
    end
  end

  # Every test in its own way, once.
  def test_every_kind_of_failure_is_confirmed
    code = <<~RUBY
      #{FIRST}
      suite('Raises') { def test_it = (raise 'x' if first?(1)) }
      suite('Fails') { def test_it = refute(first?(2)) }
      suite('Exits') { def test_it = (exit(0) if first?(3)) }
      suite('Around') { def self.run_suite(...) = super.tap { raise 'x' if first?(4) }; def test_it = pass }
      suite('After') { def teardown = (raise 'x' if first?(5)); def test_it = skip }
      suite('Dies') { def test_it = (exit!(3) if Process.pid != PARENT && first?(6)) }
      PARENT = Process.pid
      suite('Good') { def test_it = pass }
    RUBY
    { 'fork' => 5, 'thread' => 4 }.slice(*POOLS).each do |pool, count|
      run = MinitestRuns.suite(code, workers: 3, pool: pool, clashes: true)

      assert_passed run
      assert_match(/^7 runs, \d assertions, 0 failures, 0 errors, 1 skips$/, run.out)
      assert_equal count, run.out[/^Failed with.*/m].scan(/^  \w+: \S/).size, run.out
    end
  end

  def test_what_fails_again_is_reported_once_and_as_in_a_serial_run # rubocop:disable Minitest/MultipleAssertions
    code = <<~RUBY
      #{FIRST}
      4.times { |n| suite("S\#{n}") { define_method(:test_it) { flunk(first?(n) ? 'first' : 'second') if n == 2 } } }
    RUBY
    each_pool(code, clashes: false) do |run|
      assert_failed run
      assert_equal '4 runs, 1 assertions, 1 failures, 0 errors, 0 skips', run.totals
      assert_equal %w[second], run.out.scan(/^first$|^second$/)
      assert_equal "#{run.totals}\n", run.out.lines.last
    end
  end

  # `once` finds in its second run what it has left behind in the first, which is not its fault.
  def test_only_a_test_that_fails_both_times_has_failed
    code = <<~RUBY
      #{FIRST}
      suite('A') do
        def test_clash = (raise 'x' if first?(1))
        def test_once = assert(Dir.mkdir('left'))
        def test_real = assert(!ENV['REAL'])
      end
      suite('B') { def test_b = pass }
    RUBY
    { nil => 0, '1' => 1 }.each do |real, failures|
      each_pool(code, env: { 'REAL' => real }) do |run|
        assert_equal "4 runs, 3 assertions, #{failures} failures, 0 errors, 0 skips", run.totals
        assert_match(/^  A\S*: test_clash in suite.rb, RuntimeError: x$/, run.out)
      end
    end
  end

  # Its results are those of a serial run: `always` fails the first time in each run, `once` only in the first.
  def test_a_test_that_its_class_runs_several_times_has_all_its_results
    code = <<~RUBY
      #{FIRST}
      suite('A') do
        def self.run(klass, name, reporter) = 2.times { super }
        times = 0
        define_method(:test_always) { assert((times += 1).even?) }
        def test_once = refute(first?(1))
      end
      suite('B') { def test_b = pass }
    RUBY
    each_pool(code) do |run|
      assert_failed run
      assert_equal '5 runs, 5 assertions, 1 failures, 0 errors, 0 skips', run.totals
      assert_match(/^  A: test_once in suite.rb, Expected true to not be truthy/, run.out)
    end
  end

  # It has not failed, but it has not passed either.
  def test_a_test_that_is_skipped_when_it_runs_alone
    code = "#{FIRST}\nsuite('A') { def test_it = (first?(1) ? raise('x') : skip) }\nsuite('B') { def test_b = pass }"
    each_pool(code) do |run|
      assert_includes run.out, '  A: test_it in suite.rb (skipped when alone), RuntimeError: x'
      assert_equal '2 runs, 1 assertions, 0 failures, 0 errors, 1 skips', run.totals
    end
  end

  # What comes after the failure cannot be its reason; and where Rails deals out single tests, what
  # comes before it cannot be either.
  # On threads such classes run one after another, and if that with the failure is the first, it is final.
  def test_a_second_run_leaves_out_what_it_can
    skip unless POOLS.include?('fork')

    code = <<~RUBY
      #{FIRST}
      require 'fast_rspec/minitest/pool/settings'
      FastRspec::MinitestPool.split_classes = true if ENV['SPLIT']
      suite('A') do
        5.times do |n|
          define_method("test_\#{n}") { puts "ran \#{n}"; flunk if n == 2 && (ENV['REAL'] || first?(1)) }
        end
      end
      suite('B') { def test_b = pass }
    RUBY
    [nil, '1'].product([nil, '1']).each do |split, real|
      env = { 'PLAIN' => '1', 'SPLIT' => split, 'REAL' => real }
      run = MinitestRuns.suite(code, workers: 2, env: env, clashes: !real)
      ran = run.out.scan(/ran (\d)/).flatten

      assert_equal "6 runs, #{real ? 2 : 1} assertions, #{real ? 1 : 0} failures, 0 errors, 0 skips", run.totals
      assert_equal split ? ['2'] : ran.first(ran.index('2') + 1), ran.drop(5)
    end
  end

  # Classes come in as they are done; the list at the end does not show it.
  def test_failures_are_listed_in_the_order_of_a_serial_run
    code = <<~RUBY
      #{FIRST}
      8.times do |n|
        suite("S\#{n}") { define_method(:test_it) { sleep(n.odd? ? 0.2 : 0.01) if ENV['UNEVEN']; n == 3 ? skip : flunk if n > 2 } }
      end
    RUBY
    failures = ->(run) { run.out.scan(/^S\d#test_it/) }
    serial = MinitestRuns.suite(code, '-v', '--seed', '3', env: { 'PLAIN' => '1' })

    POOLS.each do |pool|
      run = MinitestRuns.suite(code, '-v', '--seed', '3', workers: 4, pool: pool, env: { 'UNEVEN' => '1' })
      list = ->(result) { result.out[/^  1\) .*(?=^\d+ runs)/m].scan(/^S\d/) }

      assert_equal 5, list.call(serial).size
      assert_equal list.call(serial), list.call(run)
      assert_equal failures.call(serial).sort, failures.call(run).sort
    end
  end

  # Rails' option, and its reporter's way to end a run. The first three have a false alarm.
  FAIL_FAST = <<~RUBY.freeze
    #{FIRST}
    module Plugin
      class FailFast < Minitest::AbstractReporter
        def record(result) = (raise Interrupt unless result.passed?)
      end
      def self.minitest_plugin_options(opts, options) = opts.on('--fail-fast') { options[:fail_fast] = true }
      def self.minitest_plugin_init(_) = Minitest.reporter << FailFast.new
    end
    Minitest.register_plugin Plugin
    40.times { |n| suite("S\#{n}") { define_method(:test_it) { sleep 0.05; flunk if n == REAL || (n < 3 && first?(n)) } } }
  RUBY

  def test_fail_fast_goes_on_after_a_false_alarm
    each_pool("REAL = nil\n#{FAIL_FAST}", '--seed', '1', '--fail-fast') do |run|
      assert_passed run
      assert_includes run.out, '40 runs'
    end
  end

  def test_fail_fast_ends_the_run_after_a_real_failure
    each_pool("REAL = 1\n#{FAIL_FAST}", '--seed', '1', '--fail-fast', clashes: true) do |run|
      assert_failed run
      assert_includes run.totals, ' 1 failures,'
      assert_operator run.totals.to_i, :<, 40
    end
  end

  # As minitest-retry does it: the second run has all its attempts, too.
  def test_tests_that_are_retried
    code = <<~RUBY
      #{FIRST}
      Minitest.singleton_class.prepend(Module.new do
        def run_one_method(klass, name)
          2.times.map { super }.find(&:passed?) || super
        end
      end)
      suite('A') { def test_it = refute(3.times.any? { |n| first?(n) }) }
      suite('B') { def test_it = pass }
    RUBY
    each_pool(code) do |run|
      assert_passed run
      assert_match(/^  A: test_it in suite.rb, Expected true to not be truthy/, run.out)
    end
  end

  def test_switched_off_a_first_failure_is_final
    code = "#{FIRST}\nsuite('A') { def test_it = refute(first?(1)) }\nsuite('B') { def test_it = pass }"
    each_pool(code, env: { 'FAST_RSPEC_CONFIRM' => '0' }, clashes: false) do |run|
      assert_failed run
      assert_match(/ of the first failure had run\. If it passes, tests in other workers were .*\nReproduce: /, run.out)
    end
  end

  def test_switched_off_a_test_that_ends_its_worker_has_failed
    skip unless POOLS.include?('fork')

    code = "#{FIRST}\nsuite('A') { def test_it = (exit!(true) if first?(1)) }\nsuite('B') { def test_it = pass }"
    run = MinitestRuns.suite(code, workers: 3, pool: 'fork', env: { 'FAST_RSPEC_CONFIRM' => '0' })

    assert_failed run
    assert_match(/^RuntimeError: result not reported: worker \d died \(.*exit 0\)$/, run.out)
  end

  private

  def each_pool(code, *, clashes: true, **)
    POOLS.each { |pool| yield MinitestRuns.suite(code, *, workers: 3, pool: pool, clashes: clashes, **) }
  end
end
