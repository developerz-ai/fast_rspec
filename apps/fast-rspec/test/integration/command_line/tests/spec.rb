describe 'Thing' do
  i_suck_and_my_tests_are_order_dependent!
  before { @a = 1 }
  after { @a = nil }
  let(:b) { 2 }
  subject { [1, 2] }
  it('works') { _(@a).must_equal 1 }
  it('fails') { _(b).must_equal 3 }
  it 'pends'
  it('must bes') { _(subject).must_be_empty }
  it('raises') { _ { raise 'x' }.must_raise ArgumentError }
  it('expect') { expect(1).wont_equal 1 }
  it('value') { value(nil).must_be_nil }
  it('old') { 1.must_equal 1 }
  describe('nested') { it('inner') { _(1).must_be :>, 2 }; describe(String) { it('deep') { } } }
  it('ünï çode') { _(1).must_equal 2 }
end
describe(Array) { it('x') { _([]).must_be_kind_of Hash } }
class FooTest < Minitest::Spec; it('c') { flunk }; end
