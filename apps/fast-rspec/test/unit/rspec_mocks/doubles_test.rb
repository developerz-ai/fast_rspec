# frozen_string_literal: true

require_relative 'support'

class RSpecDoublesTest < Minitest::Test
  include RSpecMocksSupport

  class Account
    def self.open(name) = name
    def balance = 10
    def deposit(amount, note: nil) = [amount, note]
  end

  def test_unexpected_messages
    assert_fails('#<Double "bob"> received unexpected message :hi with (1)') { double('bob').hi(1) }
    assert_passes { double.as_null_object.anything.at.all }
  end

  def test_counts
    assert_fails("(Double \"d\").go(no args)\n    expected: 1 time with no arguments\n    " \
                 'received: 0 times with no arguments') do
      expect(double('d')).to receive(:go).with(no_args)
    end
    assert_passes do
      subject = double
      expect(subject).to receive(:go).at_most(:twice)
      2.times { subject.go }
    end
  end

  def test_a_missing_call_names_the_arguments_even_if_they_are_all_nil
    assert_fails("(Double \"d\").go(nil)\n    expected: 1 time with arguments: (nil)\n    received: 0 times") do
      expect(double('d')).to receive(:go).with(nil)
    end
  end

  def test_arguments
    assert_fails("#<Double \"d\"> received :go with unexpected arguments\n  expected: (1)\n       got: (2)") do
      subject = double('d')
      expect(subject).to receive(:go).with(1)
      subject.go(2)
    end
    assert_passes do
      subject = double
      allow(subject).to receive(:go).with(hash_including(a: 1), any_args).and_return(:ok)
      raise 'wrong answer' unless subject.go({ a: 1, b: 2 }, 3, 4) == :ok
    end
  end

  # Upstream fails as it puts the diff into the message, too.
  def test_arguments_whose_diff_fits_into_no_message_fail_with_upstreams_error
    error = assert_raises(Encoding::CompatibilityError) do
      failure do
        allow(subject = double).to receive(:go).with("a\nb".encode('UTF-16LE'))
        subject.go("a\nc".encode('UTF-16LE'))
      end
    end

    assert_match(/\Aincompatible character encodings/, error.message)
  end

  def test_a_falsy_argument_after_a_wildcard_still_counts
    assert_includes failure {
      expect(subject = double).to receive(:go).with(any_args, nil)
      subject.go(1, 2)
    }, 'expected: (*(any args), nil)'
    assert_passes do
      allow(subject = double).to receive(:go).with(array_including([1], nil)).and_return(:ok)
      raise 'wrong answer' unless subject.go([[1], nil]) == :ok
    end
  end

  # Each call used to copy the whole call history: 20,000 calls took about 30 seconds.
  def test_a_long_run_of_expected_calls_stays_linear
    growth = growth_in_time do |calls|
      expect(subject = double).to receive(:tick).exactly(calls).times
      calls.times { subject.tick }
    end

    assert_operator growth, :<, 10
  end

  # A matching call used to look through the whole history for the advice it withdraws.
  def test_calls_alternating_with_ones_a_default_stub_takes_stay_linear
    growth = growth_in_time do |calls|
      allow(subject = double).to receive(:tick)
      expect(subject).to receive(:tick).with(1).exactly(calls).times
      calls.times do
        subject.tick(2)
        subject.tick(1)
      end
    end

    assert_operator growth, :<, 10
  end

  def test_a_matching_call_withdraws_the_advice_of_earlier_ones
    message = failure do
      allow(subject = double('d')).to receive(:tick)
      expect(subject).to receive(:tick).with(1).twice
      subject.tick(2)
      subject.tick(1)
    end

    assert_equal "(Double \"d\").tick(1)\n    expected: 2 times with arguments: (1)\n    " \
                 'received: 1 time with arguments: (1)', message
  end

  def test_order
    assert_fails('#<Double (anonymous)> received :second out of order') do
      subject = double
      expect(subject).to receive(:first).ordered
      expect(subject).to receive(:second).ordered
      subject.second
    end
  end

  def test_spies
    assert_passes do
      subject = spy
      subject.go(1)
      expect(subject).to have_received(:go).with(1).once
    end
    assert_includes failure { expect(spy).to have_received(:go) }, 'expected: 1 time with any arguments'
  end

  def test_spies_take_keywords_and_options_hashes_for_each_other
    assert_passes do
      subject = spy
      subject.go(1, { great: 'value' })
      subject.stop(great: 'value')
      expect(subject).to have_received(:go).with(1, great: 'value')
      expect(subject).to have_received(:stop).with({ great: 'value' })
    end
    assert_includes(failure do
      expect(subject = double).to receive(:go).with(great: 'value')
      subject.go({ great: 'value' })
    end, '(options hash)')
  end

  def test_verifying_doubles
    assert_passes { instance_double(Account, deposit: 1).deposit(5, note: 'x') }
    assert_includes failure {
      instance_double(Account, withdraw: 1)
    }, 'does not implement the instance method: withdraw'
  end

  def test_arguments_to_verifying_doubles
    assert_passes { class_double(Account, open: 1).open('x') }
    error = begin
      failure { instance_double(Account, deposit: 1).deposit }
    rescue ArgumentError => e
      e.message
    end

    assert_equal 'Wrong number of arguments. Expected 1, got 0.', error
  end

  def test_doubles_do_not_outlive_their_example
    leaked = nil
    assert_passes { leaked = double('old', a: 1) }
    assert_includes failure { leaked.hi }, 'has leaked into another example'
  end

  private

  # How much longer the example takes for 10,000 calls than for 2,500: about 4 when linear, 16
  # when quadratic. Counted in CPU time, as other tests run at the same time; JRuby has no such
  # clock.
  def growth_in_time(&example)
    clock = RUBY_ENGINE == 'jruby' ? Process::CLOCK_MONOTONIC : Process::CLOCK_THREAD_CPUTIME_ID
    small, large = [2_500, 10_000].map do |calls|
      started = Process.clock_gettime(clock)
      assert_passes { instance_exec(calls, &example) }
      Process.clock_gettime(clock) - started
    end
    large / small
  end
end
