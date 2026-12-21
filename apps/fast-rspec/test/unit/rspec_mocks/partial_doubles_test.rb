# frozen_string_literal: true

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

  def test_methods_come_back
    greeter = Greeter.new
    assert_passes do
      allow(greeter).to receive(:greet).and_return('stubbed')
      raise 'not stubbed' unless greeter.greet == 'stubbed'
    end
    assert_equal 'hi you', greeter.greet
    assert_equal [], greeter.singleton_methods(false)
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
