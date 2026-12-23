# frozen_string_literal: true

require 'fast_rspec/minitest/spec'
require 'fast_rspec/minitest/mock'
require 'fast_rspec/minitest/path_expander'
require 'fast_rspec/minitest/pool/run'

# The parts of Minitest that work without a run.
class MinitestLibraryTest < Minitest::Test
  class Subject
    include Minitest::Assertions

    attr_accessor :assertions

    def initialize
      self.assertions = 0
    end
  end

  def test_assert_raises_returns_the_error_and_lets_skips_through # rubocop:disable Minitest/MultipleAssertions
    assert_equal 'x', subject.assert_raises(KeyError, IndexError) { raise KeyError, 'x' }.message
    assert_equal 'Skipped', failure { subject.assert_raises(ArgumentError) { subject.skip } }.result_label
    assert_includes failure { subject.assert_raises(KeyError, 'why') { raise 'other' } }.message,
                    "why.\n[KeyError] exception expected, not\nClass: <RuntimeError>\nMessage: <\"other\">"
    assert_equal 'KeyError expected but nothing was raised.', failure { subject.assert_raises(KeyError) { 1 } }.message
  end

  def test_long_or_multiline_values_are_diffed
    message = failure { subject.assert_equal("a\nb", "a\nc") }.message

    assert_equal "--- expected\n+++ actual\n@@ -1,2 +1,2 @@\n \"a\n-b\"\n+c\"\n", message
    assert_equal "Expected: 1\n  Actual: 2", failure { subject.assert_equal(1, 2) }.message
  end

  def test_capture_restores_the_streams_after_an_error
    before = [$stdout, $stderr]

    captured = subject.capture_io do
      puts 'out'
      $stderr.print 'err'
    end

    assert_equal %W[out\n err], captured
    failure { subject.capture_io { subject.flunk } }

    assert_equal before, [$stdout, $stderr]
  end

  def test_mock_checks_arguments_order_and_missing_calls # rubocop:disable Minitest/MultipleAssertions
    mock = Minitest::Mock.new.expect(:add, 3, [1, Integer]).expect(:add, 9, [4, 5], currency: 'EUR')

    assert_equal 3, mock.add(1, 2)
    # Upstream prints the keywords as Hash#inspect does, which Ruby 3.4 changed.
    keywords = { currency: 'EUR' }.inspect[1..-2]

    assert_equal "Expected add(4, 5, #{keywords}) => 9, got [add(1, Integer) => 3]", error { mock.verify }.message
    assert_equal 'mocked method :add called with unexpected arguments [4, 6]',
                 error { mock.add(4, 6, currency: 'EUR') }.message
    assert_equal 9, mock.add(4, 5, currency: 'EUR')
    assert mock.verify
    assert_includes error { mock.remove }.message, 'unmocked method :remove'
  end

  def test_stub_replaces_a_method_for_the_block_only
    clock = Class.new { def self.now(zone: nil) = [:real, zone] }

    clock.stub(:now, ->(zone:) { [:fake, zone, clock.__minitest_stub__now] }) do
      assert_equal [:fake, 'UTC', [:real, nil]], clock.now(zone: 'UTC')
    end
    assert_equal [:real, nil], clock.now
    refute_respond_to clock, :__minitest_stub__now
  end

  def test_failure_location_is_the_caller_of_the_outermost_helper
    error = Minitest::Assertion.new
    error.set_backtrace(["/g/lib/fast_rspec/minitest/assertions.rb:1:in 'Minitest::Assertions#assert'",
                         "/app/test/helper.rb:2:in 'Helper#assert_costs'", "/app/test/a_test.rb:3:in 'ATest#test_a'"])

    assert_equal '/app/test/a_test.rb:3', error.location
  end

  def test_large_or_declared_classes_are_sliced_and_others_stay_whole
    plain = suite(40)
    large = suite(60)
    parallel = suite(40) { parallelize_me! }
    ordered = suite(60) { i_suck_and_my_tests_are_order_dependent! }
    units = units([plain, large, parallel, ordered], 4).group_by(&:klass)

    sizes = [plain, large, parallel, ordered].map { |klass| units[klass].size }

    assert_equal [1, 3, 1, 1], sizes
    assert_equal large.runnable_methods, units[large].flat_map(&:names)
  ensure
    forget(plain, large, parallel, ordered)
  end

  # One test takes 6 of 9 seconds, more than a worker's share. The names of the slices tell which
  # tests they have, so that they can be made again without the log.
  def test_slices_follow_the_time_their_tests_take
    klass = suite(4) { parallelize_me! }
    whole = units([klass], 1).first
    log = FastRspec::Runner::RuntimeLog.new(nil)
    log.record(whole.group, FastRspec::Runner::RuntimeLog::Entry.new(9.0, 4, false, { whole.names[1] => 6.0 }))
    slices = units([klass], 2, log)

    assert_equal [whole.names[0, 1], whole.names[1, 1], whole.names[2, 2]], slices.map(&:names)
    assert_equal slices, FastRspec::MinitestPool::Planner.new({}).named(slices.map(&:id), [klass])
  ensure
    forget(klass)
  end

  def test_units_of_classes_with_the_same_name_have_different_ids
    same = Array.new(2) { suite(1) { define_singleton_method(:name) { 'Same' } } }

    assert_equal %w[Same Same~2], units(same, 2).map(&:id)
    assert_equal %w[Same~2 Same], units(same.reverse, 2).map(&:id)
  ensure
    forget(*same)
  end

  def test_lines_become_a_name_pattern
    line = __LINE__ + 1
    klass = suite(0) { define_method(:test_here) { 1 } }
    klass.define_singleton_method(:name) { 'Here' }
    args = ["#{__FILE__}:#{line}"]
    Minitest::PathExpander.new(args).process { |_file| nil }

    # Tests of files named without a line are selected too: here, the rest of the suite.
    assert_equal '-n', args.first
    assert_match(/\bHere#test_here\b/, args.last)
    refute_includes args.last, 'test_long_or_multiline_values_are_diffed'
  ensure
    forget(klass)
  end

  private

  def subject = @subject ||= Subject.new

  def failure
    yield
    nil
  rescue Minitest::Assertion => e
    e
  end

  def error
    yield
    nil
  rescue StandardError => e
    e
  end

  def units(suites, workers, log = FastRspec::Runner::RuntimeLog.new(nil))
    FastRspec::MinitestPool::Planner.new({}).units(suites, workers, log)
  end

  def suite(size, &)
    Minitest.seed ||= 1
    Class.new(Minitest::Test) do
      size.times { |number| define_method("test_#{number}") { pass } }
      class_eval(&) if block_given?
    end
  end

  def forget(*klasses) = klasses.each { |klass| Minitest::Runnable.runnables.delete(klass) }
end
