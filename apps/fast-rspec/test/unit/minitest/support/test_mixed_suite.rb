# frozen_string_literal: true

require 'json'

# One of everything that can happen to a test, for comparing serial, fork and thread runs.
module MixedSuite
  # Writes what a third-party reporter gets to see, in an order that does not depend on workers.
  class Recorder < Minitest::AbstractReporter
    def initialize
      super
      @seen = []
      @announced = []
    end

    def prerecord(klass, name) = @announced << "#{klass.name}##{name}"

    def record(result)
      failures = result.failures.map do |failure|
        [failure.class.name, failure.error.class.name, failure.message.gsub(/0x\h+/, '0x'), failure.location]
      end
      @seen << [result.klass, result.name, result.class.name, result.result_code, result.assertions,
                result.metadata? ? result.metadata.to_a : nil, result.source_location, failures]
    end

    def report
      File.write(ENV.fetch('MIXED_SUITE_REPORT'), JSON.generate([@seen.sort_by(&:to_s), @announced.sort]))
    end
  end

  def self.minitest_plugin_init(_options) = Minitest.reporter << Recorder.new
end
Minitest.register_plugin(MixedSuite)

class OutcomesTest < Minitest::Test
  class Custom < StandardError; end

  # Cannot be marshalled.
  class Holder < StandardError
    def initialize(message = nil)
      super
      @proc = -> {}
    end
  end

  # An assertion upstream does not sanitise.
  class OddAssertion < Minitest::Assertion
    def initialize(message = nil)
      super
      @proc = -> {}
    end
  end

  def test_pass = assert_equal(2, 1 + 1)
  def test_failure = assert_equal(1, 2)
  def test_error = raise(Custom, 'custom')
  def test_skip = skip('later')
  def test_unmarshalable_error = raise(Holder, 'held')
  def test_unmarshalable_failure = raise(OddAssertion, 'odd')
  def test_anonymous_error = raise(Class.new(StandardError), 'nameless')

  def test_metadata
    metadata[:shot] = 'a.png'
    pass
  end

  def test_output
    assert_output("hi\n") { puts 'hi' }
  end

  def test_class_unknown_to_the_parent
    Object.const_set(:LateError, Class.new(StandardError)) unless defined?(LateError)
    raise LateError, 'late'
  end
end

class TeardownTest < Minitest::Test
  def teardown = raise('in teardown')
  def test_both = flunk('in test')
end

class OrderedTest < Minitest::Test
  i_suck_and_my_tests_are_order_dependent!
  STATE = [] # rubocop:disable Style/MutableConstant -- shared state is the point

  def test_a = STATE << 1
  def test_b = assert_equal([1], STATE)
end

class ThreadSafeTest < Minitest::Test
  parallelize_me!

  120.times { |number| define_method("test_#{number}") { assert_equal number, number.to_s.to_i } }
end

class LargeTest < Minitest::Test
  90.times { |number| define_method("test_#{number}") { number == 13 ? flunk('unlucky') : pass } }
end

describe 'a spec' do
  let(:list) { [1] }

  before { list << 2 }

  it('has values') { _(list).must_equal [1, 2] }
  it('is pending')

  describe 'nested' do
    before { list << 3 }

    it('inherits') { _(list).must_equal [1, 2, 3] }
    it('fails') { _(list).must_be_empty }
  end
end
