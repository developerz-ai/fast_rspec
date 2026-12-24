# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require_relative 'support'

class RSpecPartialDoublesTest < Minitest::Test
  include RSpecMocksSupport

  class Greeter
    LANGUAGE = :en

    def self.build = new
    def greet(name = 'you') = "hi #{name}"

    private

    def secret = 1
  end

  module Refusing
    LEVEL = 1

    class << self
      attr_accessor :willing

      def module_eval(...) = willing ? super : raise('refused')
    end
  end

  def test_methods_come_back
    greeter = Greeter.new
    assert_passes do
      allow(greeter).to receive(:greet).and_return('stubbed')
      raise 'not stubbed' unless greeter.greet == 'stubbed'
    end
    assert_equal 'hi you', greeter.greet
    assert_equal [], greeter.singleton_methods(false)
  end

  # Kernel#inspect of Ruby 4.0 asks the object about a method of its own.
  def test_inspecting_an_object_is_no_call_to_its_stubbed_respond_to
    greeter = Greeter.new
    assert_passes do
      expect(greeter).to receive(:respond_to?).with(:greet).once.and_return(false)
      greeter.inspect
      raise 'not stubbed' if greeter.respond_to?(:greet)
    end
  end

  def test_the_question_that_inspect_asks_can_be_stubbed_for_others
    greeter = Greeter.new
    answers = []
    assert_passes do
      expect(greeter).to receive(:respond_to?).with(:instance_variables_to_inspect).once.and_return(:stubbed)
      answers << greeter.respond_to?(:instance_variables_to_inspect) << greeter.inspect[/Greeter/]
    end
    assert_equal [:stubbed, 'Greeter'], answers
    refute_nil(failure do
      expect(greeter).not_to receive(:respond_to?)
      greeter.respond_to?(:instance_variables_to_inspect, true)
    end)
  end

  def test_a_block_given_to_a_stubbed_method_is_no_reason_to_warn
    skip 'Ruby 3.4 has that warning' unless Warning.respond_to?(:categories) &&
                                            Warning.categories.include?(:strict_unused_block)

    lib = File.expand_path('../../../lib', __dir__)
    code = "require 'rspec/mocks/standalone'; o = Object.new; " \
           'allow(o).to receive(:go).and_return(1); allow(o).to receive_messages(stop: 1); o.go { }; o.stop { }'
    output, = Open3.capture2e(RbConfig.ruby, '-W:strict_unused_block', "-I#{lib}/compat", "-I#{lib}", '-e', code)

    assert_equal '', output
  end

  def test_an_exception_may_come_with_its_cause
    greeter = Greeter.new
    cause = IOError.new('closed')
    raised = nil
    assert_passes do
      allow(greeter).to receive(:greet).and_raise(ArgumentError, 'bad', cause:)
      begin
        greeter.greet
      rescue ArgumentError => e
        raised = e
      end
    end
    assert_equal ['bad', cause], [raised.message, raised.cause]
  end

  def test_a_stubbed_constant_is_put_back_where_it_was_defined
    skip 'const_set leaves no location on TruffleRuby' if RUBY_ENGINE == 'truffleruby'

    before = Greeter.const_source_location(:LANGUAGE)
    assert_passes do
      stub_const("#{Greeter}::LANGUAGE", :fr)
      raise 'not stubbed' unless Greeter::LANGUAGE == :fr
    end
    assert_passes { hide_const("#{Greeter}::LANGUAGE") }

    assert_equal [:en, before], [Greeter::LANGUAGE, Greeter.const_source_location(:LANGUAGE)]
  end

  # As upstream, by the module's own `module_eval`. What that raises is an error of the example.
  def test_a_constant_of_a_module_that_refuses_module_eval_is_not_put_back
    skip 'const_set leaves no location on TruffleRuby' if RUBY_ENGINE == 'truffleruby'

    error = assert_raises(RuntimeError) { failure { stub_const("#{Refusing}::LEVEL", 2) } }
    defined = Refusing.const_defined?(:LEVEL)
    close_the_scope_of(Refusing)

    assert_equal ['refused', false, 1], [error.message, defined, Refusing::LEVEL]
  end

  # Upstream, too, leaves it open when putting something back raises. Other tests would run in it.
  def close_the_scope_of(mod)
    mod.const_set(:LEVEL, 2)
    mod.willing = true
    RSpec::Mocks.teardown
  ensure
    mod.willing = false
  end

  def test_visibility_is_kept
    greeter = Greeter.new
    assert_passes do
      allow(greeter).to receive(:secret).and_return(2)
      raise 'made public' if greeter.respond_to?(:secret)
    end
    assert_equal 1, greeter.__send__(:secret)
  end

  def test_original_can_be_called_and_wrapped
    greeter = Greeter.new
    answers = []
    assert_passes do
      allow(greeter).to(receive(:greet).and_wrap_original { |original, name| original.call(name).upcase })
      answers << greeter.greet('bob')
      allow(greeter).to receive(:greet).with('ann').and_call_original
      answers << greeter.greet('ann')
    end
    assert_equal ['HI BOB', 'hi ann'], answers
  end

  def test_any_instance
    assert_passes do
      allow_any_instance_of(Greeter).to receive(:greet) { |greeter, name| [greeter.class, name] }
      raise 'not stubbed' unless Greeter.build.greet('x') == [Greeter, 'x']
    end
    assert_equal 'hi you', Greeter.new.greet
    assert_equal('Exactly one instance should have received the following message(s) but didn\'t: greet',
                 failure { expect_any_instance_of(Greeter).to receive(:greet) })
  end

  def test_chains
    greeter = Greeter.new
    assert_passes do
      allow(greeter).to receive_message_chain(:one, :two, three: 3)
      raise 'broken chain' unless greeter.one.two.three == 3
    end
    assert_equal [], greeter.singleton_methods(false)
  end

  def test_constants
    seen = []
    assert_passes do
      stub_const("#{Greeter.name}::LANGUAGE", :de)
      stub_const('RSpecNoSuch::Constant', 1)
      seen << Greeter::LANGUAGE << RSpecNoSuch::Constant
      hide_const("#{Greeter.name}::LANGUAGE")
      seen << Greeter.const_defined?(:LANGUAGE)
    end
    assert_equal [:de, 1, false], seen
    assert_equal [:en, false], [Greeter::LANGUAGE, Object.const_defined?(:RSpecNoSuch)]
  end

  def test_refuses_what_it_cannot_undo
    [:symbol, Object.new.freeze].each do |frozen|
      error = begin
        failure { allow(frozen).to receive(:x) }
      rescue ArgumentError => e
        e.message
      end

      assert_includes error, 'Cannot proxy frozen objects'
    end
  end
end
