# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/expectations'

# `should` on every object would show in other tests of this process.
RSpec::Expectations.configuration.syntax = :expect

class RSpecMatchersTest < Minitest::Test
  # Mixed into the test itself, `expect` and the matchers would shadow the harness.
  class Example
    include RSpec::Matchers

    def self.failure(&)
      new.instance_exec(&)
      nil
    rescue RSpec::Expectations::ExpectationNotMetError => e
      e.message
    end
  end

  def test_eq
    assert_passes { expect(1).to eq(1.0) }
    assert_fails("\nexpected: 2\n     got: 1\n\n(compared using ==)\n") { expect(1).to eq(2) }
    assert_fails("\nexpected: value != 1\n     got: 1\n\n(compared using ==)\n") { expect(1).not_to eq(1) }
  end

  def test_multiline_strings_are_diffed
    message = Example.failure { expect("a\nb\n").to eq("a\nc\n") }

    assert_includes message, "Diff:\n@@ -1,2 +1,2 @@\n a\n-c\n+b\n"
  end

  def test_custom_message
    assert_fails('nope') { expect(1).to eq(2), 'nope' }
    assert_fails('later') { expect(1).to eq(2), -> { 'later' } }
  end

  def test_a_string_includes_nothing_but_strings_and_patterns
    assert_passes { expect('a1').to include('a', /\d/) }
    assert_passes { expect('a1').not_to include(1) }
    hash = RUBY_VERSION < '3.4' ? '{:a => 1}' : '{a: 1}'

    assert_fails(%(expected "a1" to include #{hash}\nDiff:\n@@ -1 +1 @@\n-:a => 1,\n+"a1"\n)) do
      expect('a1').to include({ a: 1 })
    end
  end

  # As upstream: its `include?` is asked again for the diff, where nothing but a failed expectation comes.
  def test_something_else_expected_of_a_string_raises
    [1, nil, :a].each { |item| assert_raises(TypeError) { Example.failure { expect('a1').to include(item) } } }
    assert_fails('expected "a1" to include 1') { expect('a1').to include('a', 1) }
  end

  def test_predicates
    assert_passes { expect([]).to be_empty }
    assert_fails('expected `[1].empty?` to be truthy, got false') { expect([1]).to be_empty }
    assert_passes { expect({ a: 1 }).to have_key(:a) }
  end

  def test_a_falsy_expected_element_still_counts
    assert_fails('expected [nil, :y] to start with nil and :x') { expect([nil, :y]).to start_with(nil, :x) }
  end

  def test_raised_errors
    assert_passes { expect { raise ArgumentError, 'x' }.to raise_error(ArgumentError, 'x') }
    assert_fails('expected ArgumentError but nothing was raised') { expect { nil }.to raise_error(ArgumentError) }
  end

  def test_blocks
    list = []
    assert_passes { expect { list << 1 }.to change(list, :size).by(1) }
    assert_passes { expect { |probe| [1, 2].each(&probe) }.to yield_successive_args(1, 2) }
    assert_passes { expect { $stdout.puts 'hi' }.to output("hi\n").to_stdout }
  end

  def test_output_is_read_from_the_capture_even_when_the_block_swaps_the_stream
    elsewhere = StringIO.new
    assert_passes { expect { ($stdout << 'a') && ($stdout = elsewhere) }.to output('a').to_stdout }
    assert_passes { expect { ($stderr << 'b') && ($stderr = elsewhere) }.to output('b').to_stderr }
  end

  def test_a_block_that_yields_the_nil_it_should_not_is_told_so
    assert_fails("expected given block not to yield with arguments, but yielded with expected arguments\n" \
                 "expected not: [nil]\n         got: [nil]") do
      expect { |block| [nil].each(&block) }.not_to yield_with_args(nil)
    end
  end

  # Upstream takes everything but a StandardError for a block that has thrown nothing, failed expectations too.
  def test_an_error_in_a_block_that_should_not_throw_is_not_lost
    assert_fails('no') { expect { expect(1).to eq(2), 'no' }.not_to throw_symbol(:a) }
    assert_raises(NotImplementedError) { Example.failure { expect { raise NotImplementedError }.not_to throw_symbol } }
  end

  def test_composition
    assert_passes { expect({ a: [1, 'two'] }).to match(a: [be_an(Integer), start_with('t')]) }
    assert_passes { expect(5).to((be > 3).and(be_odd)) }
    message = Example.failure { expect(5).to eq(6).or be_even }

    assert_includes message, '...or:'
  end

  def test_compound_checks_both_matchers
    assert_includes Example.failure { expect(4).to((be > 3).and(be_odd)) }, 'expected `4.odd?` to be truthy'
  end

  # Asking them again for the message and for the diff doubled the work with each `and`.
  def test_a_long_chain_asks_each_matcher_once
    asked = []
    odd = Class.new(RSpec::Matchers::BuiltIn::BaseMatcher) do
      define_method(:match) { |number, actual| (asked << number) && actual.odd? }
      define_method(:description) { "no. #{expected}" }
      define_method(:failure_message) { "#{description} fails" }
      define_method(:diffable?) { true }
    end
    message = Example.failure { expect(4).to((1..8).map { |number| odd.new(number) }.reduce(:and)) }

    assert_equal (1..8).to_a, asked.sort
    assert_equal (1..8).map(&:to_s), message.scan(/no\. (\d+) fails/).flatten
  end

  def test_aggregated_failures
    message = Example.failure do
      aggregate_failures('both') do
        expect(1).to eq(2)
        expect(1).to eq(3)
      end
    end

    assert_includes message, 'Got 2 failures from failure aggregation block "both"'
  end

  def test_custom_matchers
    Example.include(Module.new do
      extend RSpec::Matchers::DSL

      matcher(:be_twice) { |half| match { |actual| actual == half * 2 } }
    end)
    assert_passes { expect(4).to be_twice(2) }
    assert_fails('expected 5 to be twice 2') { expect(5).to be_twice(2) }
  end

  def test_last_expectation_names_a_one_liner
    assert_passes { expect(1).to eq(1) }
    assert_equal 'is expected to eq 1', RSpec::Matchers.generated_description
    Example.failure { expect { expect(1).to eq(1) }.not_to raise_error }

    assert_equal 'is expected not to raise Exception', RSpec::Matchers.generated_description
  ensure
    RSpec::Matchers.clear_generated_description
  end

  def test_last_expectation_is_per_thread
    assert_passes { expect(1).to eq(1) }
    assert_nil Thread.new { RSpec::Matchers.generated_description }.value
  ensure
    RSpec::Matchers.clear_generated_description
  end

  def test_passing_equality_allocates_target_and_matcher_only
    skip unless RUBY_ENGINE == 'ruby'
    example = Example.new
    check = -> { example.expect(1).to example.eq(1) }
    check.call
    before = GC.stat(:total_allocated_objects)
    100.times { check.call }

    assert_operator GC.stat(:total_allocated_objects) - before, :<, 210
  end

  private

  def assert_passes(&) = assert_nil(Example.failure(&))
  def assert_fails(message, &) = assert_equal(message, Example.failure(&))
end
