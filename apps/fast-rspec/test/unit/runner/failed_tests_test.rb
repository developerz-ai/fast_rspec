# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/runner/failed_tests'
require 'tmpdir'

class FailedTestsTest < Minitest::Test
  FailedTests = FastRspec::Runner::FailedTests

  def in_project
    Dir.mktmpdir do |root|
      Dir.mkdir(File.join(root, 'tmp'))
      yield FastRspec::Runner::RuntimeLog.local(root)
    end
  end

  def error(message, at: [], type: ArgumentError) = type.new(message).tap { |one| one.set_backtrace(at) }

  # What comes back of a failure in line 3 of a file, whose test begins there.
  def saved(log, **failure)
    FailedTests.save(:rspec, [{ name: 'x', file: './spec/a_spec.rb', line: 3, run: %w[a], **failure }], log)
    FailedTests.load('rspec', log).fetch(:tests).first
  end

  def test_a_run_without_failures_forgets_those_of_the_one_before
    in_project do |log|
      2.times { FailedTests.save(:rspec, [], log) }

      assert_nil FailedTests.load('rspec', log)
      saved(log, error: error('no'))
      FailedTests.save(:minitest, [], log)

      assert_equal 1, FailedTests.load('rspec', log)[:count]
      FailedTests.save(:rspec, [], log)

      assert_nil FailedTests.load('rspec', log)
    end
  end

  def test_the_line_is_where_the_test_was_when_it_failed
    in_project do |log|
      inside = saved(log, error: error('no', at: ['lib/a.rb:9:in `x`', "#{Dir.pwd}/spec/a_spec.rb:5:in `y`"]))
      outside = saved(log, error: error('no', at: ['lib/a.rb:9:in `x`']))

      assert_equal(['spec/a_spec.rb', 5], inside.values_at(:file, :line))
      assert_equal(['spec/a_spec.rb', 3], outside.values_at(:file, :line))
    end
  end

  def test_an_error_whose_message_cannot_be_had_is_no_error_of_the_run
    in_project do |log|
      [ArgumentError, NotImplementedError, SystemStackError].each do |type|
        abstract = Class.new(StandardError) { define_method(:message) { raise type } }.new

        assert_nil FailedTests.save(:rspec, [{ error: abstract }], log)
      end
    end
  end

  def test_messages_are_text_whatever_the_tests_have_raised
    in_project do |log|
      messages = ["\e[31mred\e[0m", "\xFF".b, 'ü'.encode('UTF-16LE'), "a\xFFb", 'x' * 9999].map do |text|
        saved(log, error: error(text)).fetch(:message)
      end

      assert_equal ['ArgumentError: red', "ArgumentError: \uFFFD", 'ArgumentError: ü', "ArgumentError: a\uFFFDb"],
                   messages.first(4)
      assert_equal FailedTests::LONGEST, messages.last.size
      assert_equal 'Expected', saved(log, error: error('Expected', type: Minitest::Assertion))[:message]
    end
  end

  def test_an_error_outside_of_all_tests_is_a_message_and_nothing_else
    in_project do |log|
      FailedTests.save(:rspec, [{ error: "\nAn error occurred\n" }], log)

      assert_equal({ name: nil, file: nil, line: nil, message: 'An error occurred', run: [] },
                   FailedTests.load('rspec', log)[:tests].first)
    end
  end

  def test_a_run_in_which_everything_failed_keeps_the_first_of_them
    in_project do |log|
      FailedTests.save(:rspec, Array.new(250) { |n| { name: n.to_s, error: error('no') } }, log)
      left = FailedTests.load('rspec', log)

      assert_equal [250, 100, '0'], [left[:count], left[:tests].size, left[:tests].first[:name]]
    end
  end

  # The tests are over by then, and that some have failed is what counts.
  def test_an_error_that_cannot_say_what_it_is_does_no_harm
    mute = Class.new(StandardError) { def message = raise('no') }.new
    in_project do |log|
      FailedTests.save(:rspec, [{ name: 'x', error: mute }], log)

      assert_nil FailedTests.load('rspec', log)
    end
  end

  def test_no_place_and_damage_cost_no_run
    FailedTests.save(:rspec, [{ error: 'x' }], FastRspec::Runner::RuntimeLog.new(nil))
    in_project do |log|
      saved(log, error: error('no'))
      File.write(log.beside('failed-rspec'), '{"count":')
      _, said = capture_io { assert_nil FailedTests.load('rspec', log) }

      assert_includes said, 'failed tests not read'
    end
  end
end
