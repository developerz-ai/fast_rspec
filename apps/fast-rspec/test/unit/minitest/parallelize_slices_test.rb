# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'

# Which classes are cut up in a suite that uses Rails' `parallelize`.
class MinitestParallelizeSlicesTest < Minitest::Test
  def setup
    skip 'threads run these classes one after the other' unless Process.respond_to?(:fork)
  end

  # Rails' `parallelize` deals out the tests of any class, so a small one may be split there.
  def test_a_small_class_is_sliced_only_where_the_suite_is_used_to_it
    code = <<~RUBY
      require 'fast_rspec/minitest/pool/settings'
      FastRspec::MinitestPool.split_classes = true if ENV['SPLIT']
      class Small < Minitest::Test; 6.times { |n| define_method("test_\#{n}") { puts "pid \#{Process.pid}"; sleep 0.1 } }; end
      class Other < Minitest::Test; def test_it = pass; end
    RUBY
    whole, split = [nil, '1'].map { |set| MinitestRuns.suite(code, workers: 2, env: { 'SPLIT' => set }) }

    assert_equal([1, 2], [whole, split].map { |run| run.out.scan(/pid \d+/).uniq.size })
  end

  # Whole, it would be the last thing to run while the other worker has nothing left to do.
  def test_a_class_that_is_no_more_than_a_fair_share_is_sliced_too
    code = <<~RUBY
      require 'fast_rspec/minitest/pool/settings'
      FastRspec::MinitestPool.split_classes = true if ENV['SPLIT']
      Dir.mkdir('tmp')
      Dir.mkdir('tmp/fast_rspec')
      log = { 'Long' => [0.9, 9], 'Other' => [0.9, 9], 'Quick' => [0.1, 2] }
      File.write('tmp/fast_rspec/runtime.log', log.map { |name, (time, tests)| "\#{time}\\t\#{tests}\\t-\\tsuite.rb\\t\#{name}\\n" }.join)
      class Long < Minitest::Test; 9.times { |n| define_method("test_\#{n}") { puts "pid \#{Process.pid}"; sleep 0.1 } }; end
      class Other < Minitest::Test; 9.times { |n| define_method("test_\#{n}") { sleep 0.1 } }; end
      class Quick < Minitest::Test; 2.times { |n| define_method("test_\#{n}") { puts "of \#{self.class}"; flunk } }; end
    RUBY
    whole, split = [nil, '1'].map do |set|
      MinitestRuns.suite(code, workers: 2, env: { 'SPLIT' => set, 'FAST_RSPEC_CONFIRM' => '0' })
    end

    assert_equal([1, 2], [whole, split].map { |run| run.out.scan(/pid \d+/).uniq.size })
    assert_match(/SEQUENCE=\S*\bQuick\b(?!\[)/, split.out) # which is not cut, and keeps its name
  end

  # Counting tests, the slow class would be the last thing to run, and in one worker. A class that
  # the log knows is quick is not worth more than one message.
  def test_a_class_nobody_knows_is_sliced_where_the_suite_is_used_to_it
    code = <<~RUBY
      require 'fast_rspec/minitest/pool/settings'
      FastRspec::MinitestPool.split_classes = true
      if ENV['KNOWN']
        Dir.mkdir('tmp')
        Dir.mkdir('tmp/fast_rspec')
        File.write('tmp/fast_rspec/runtime.log', "0.3\\t3\\t-\\tsuite.rb\\tSlow\\n9.0\\t90\\t-\\tsuite.rb\\tMany\\n")
      end
      class Slow < Minitest::Test; 3.times { |n| define_method("test_\#{n}") { puts "pid \#{Process.pid}"; sleep 0.3 } }; end
      class Many < Minitest::Test; 90.times { |n| define_method("test_\#{n}") {} }; end
    RUBY
    # With this seed the slow class is the second. As the first it may all go to a worker that is ready early.
    unknown, known = [nil, '1'].map do |set|
      MinitestRuns.suite(code, '--seed', '1', workers: 2, env: { 'KNOWN' => set })
    end

    assert_equal(['93 runs, 0 assertions, 0 failures, 0 errors, 0 skips'], [unknown, known].map(&:totals).uniq)
    assert_equal([2, 1], [unknown, known].map { |run| run.out.scan(/pid \d+/).uniq.size })
  end
end
